import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/app_session.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_starter.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

import 'support/fake_app_session.dart';
import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/fake_pacing.dart';
import 'support/fake_review_run.dart';
import 'support/gated_game_store.dart';
import 'support/memory_added_models_file.dart';
import 'support/positions.dart';

final _model = testModels[1];

/// A [FakeModelStore] with [_model] installed whose [open] waits for [gate].
class _SlowModelStore extends FakeModelStore {
  _SlowModelStore() : super(installed: {_model.id});

  final gate = Completer<void>();

  @override
  Future<LlmClient> open(
    ModelInfo m, {
    Set<String> alongside = const {},
  }) async {
    await gate.future;
    return super.open(m, alongside: alongside);
  }
}

/// A client of [_model] that answers once [gate] completes.
class _SlowClient extends FakeAppLlmClient {
  _SlowClient() : super(_model.id);

  final gate = Completer<void>();

  @override
  Future<LlmReply> complete(LlmRequest request) async {
    await gate.future;
    return super.complete(request);
  }
}

/// The controller of a start that must have worked; disposed after the test.
GameController _ready(StartResult? result) {
  expect(result, isA<GameReady>());
  final c = (result! as GameReady).controller;
  addTearDown(c.dispose);
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(NetAsset.net512.load);

  late FakeDeviceServices device;
  late MemoryGameStore games;
  setUp(() {
    device = FakeDeviceServices();
    games = MemoryGameStore();
  });
  tearDown(() => device.dispose());

  AppSession session({FakeModelStore? models, int seed = 3}) =>
      fakeSession(device: device, models: models, games: games, seed: seed);

  Future<void> save(String opponent) => games.save(
    SavedGame(seed: 7, players: ['human', opponent], actions: ['pass']),
  );

  group('starting once', () {
    test('a start is ignored until the game before it is left', () async {
      final s = session();
      final c = _ready(await s.playNew(level1Bot));
      expect(c.state.seed, 3);

      expect(await s.playNew(level1Bot), isNull);
      expect(await s.watch(level1Bot, level1Bot), isNull);
      await s.leave();
      _ready(await s.playNew(level1Bot));
    });

    test('a start is ignored while a model loads', () async {
      await save(_model.id);
      final models = _SlowModelStore();
      final s = session(models: models);
      await s.load();
      final first = s.continueGame();
      expect(await s.continueGame(), isNull);
      expect(await s.playNew(_model), isNull);

      models.gate.complete();
      _ready(await first);
      expect(models.opened, [_model.id]);
    });

    test('busy names the model while it loads', () async {
      final models = _SlowModelStore();
      final s = session(models: models);
      final busy = <String?>[];
      s.addListener(() => busy.add(s.busy));
      final start = s.playNew(_model);
      await pumpEventQueue();
      expect(s.busy, 'Loading ${_model.label}…');
      models.gate.complete();
      _ready(await start);
      expect(busy, ['Loading ${_model.label}…', null]);
    });
  });

  group('a start without a game', () {
    test('tells that the model is missing and allows the next', () async {
      final s = session();
      final result = await s.playNew(_model);
      expect((result! as ModelNotInstalled).id, _model.id);
      expect(device.awake, isEmpty);
      _ready(await s.playNew(level1Bot));
    });

    test('tells why the model did not load and allows the next', () async {
      final models = _SlowModelStore();
      final s = session(models: models);
      final start = s.playNew(_model);
      models.gate.completeError('out of memory');
      final result = (await start)! as ModelLoadFailed;
      expect((result.model, result.error), (_model, 'out of memory'));
      expect(s.busy, isNull);
      expect(device.awake, isEmpty);
      _ready(await s.playNew(level1Bot));
    });

    test('there is nothing to continue without a saved game', () async {
      final s = session();
      await s.load();
      expect(await s.continueGame(), isNull);
      _ready(await s.playNew(level1Bot));
    });
  });

  group('the saved game', () {
    test('is offered once loaded, and continued', () async {
      await save('level1');
      final s = session();
      var changes = 0;
      s.addListener(() => changes++);
      expect(await s.load(), isA<ContinuableGame>());
      expect(s.saved?.detail, 'Hand 1 vs Level 1 bot · you 0, Level 1 bot 0');
      expect(changes, greaterThan(0));
      final c = _ready(await s.continueGame());
      expect((c.state.seed, c.state.history.length), (7, 1));
    });

    test('is dropped when it no longer replays', () async {
      await games.save(
        SavedGame(seed: 7, players: ['human', 'level1'], actions: ['no move']),
      );
      final s = session();
      expect(await s.load(), isA<BrokenSavedGame>());
      expect(s.saved, isNull);
      expect(await games.load(), isNull);
    });

    test('is read again when a played game is left', () async {
      final s = session();
      await s.load();
      _ready(await s.playNew(level1Bot));
      await save('level1');
      expect(s.saved, isNull);
      await s.leave();
      expect(s.saved?.game.seed, 7);
    });

    test('leaving tells when it was dropped', () async {
      final s = session();
      _ready(await s.playNew(level1Bot));
      await games.save(
        SavedGame(seed: 7, players: ['human', 'level1'], actions: ['no move']),
      );
      expect((await s.leave()).savedGameDropped, isTrue);
    });

    test('stays as it is when a match is watched', () async {
      await save('level1');
      final s = session();
      await s.load();
      final before = s.saved;
      _ready(await s.watch(level1Bot, builtInBots[1]));
      expect((await s.leave()).savedGameDropped, isFalse);
      expect(s.saved, same(before));
    });
  });

  group('leaving while the game goes on', () {
    test('drops the move of a bot that is still thinking', () async {
      final client = _SlowClient();
      final s = session(
        models: ScriptedModelStore(
          installed: {_model.id},
          clients: {_model.id: client},
        ),
      );
      await save(_model.id);
      await s.load();
      final c = _ready(await s.continueGame());
      final run = c.start();
      await pumpEventQueue();
      expect(c.thinkingSeat, 1);

      await s.leave();
      client.gate.complete();
      await run;
      await pumpEventQueue();
      expect(s.saved?.game.actions, ['pass']);
      expect((await games.load())?.actions, ['pass']);
    });

    test('waits for a move that is still being saved', () async {
      final store = games = GatedGameStore();
      final s = session();
      final c = _ready(await s.playNew(level1Bot));
      await c.start();
      store.gate = Completer();
      c.act(const PassUpcard());
      await pumpEventQueue();

      final left = s.leave();
      await pumpEventQueue();
      expect(await s.playNew(level1Bot), isNull, reason: 'not left yet');
      store.gate!.complete();
      await left;
      await pumpEventQueue();
      expect(s.saved?.game.actions, ['pass']);
      expect((await games.load())?.actions, ['pass']);
      _ready(await s.playNew(level1Bot));
    });

    test('records a game that just ended once and does not offer it', () async {
      final store = games = GatedGameStore();
      final last = greedyGame.back(1);
      // You make the last move, whichever seat that is.
      final players = ['level1', 'level1']..[last.state.turn] = 'human';
      await games.save(
        SavedGame(seed: last.seed, players: players, actions: last.actions),
      );
      final s = session();
      await s.load();
      final c = _ready(await s.continueGame());
      await c.start();
      store.gate = Completer();
      c.act(actionFromId(greedyGame.actions.last));
      await pumpEventQueue();
      expect(c.state.phase, Phase.gameOver);

      final left = s.leave();
      await pumpEventQueue();
      store.gate!.complete();
      await left;
      expect(s.saved, isNull);
      expect(await games.load(), isNull);
      expect(await games.finished(), hasLength(1));
    });

    test('lets the next game start when the last save failed', () async {
      final store = games = GatedGameStore();
      await save('level1');
      final s = session();
      await s.load();
      final c = _ready(await s.continueGame());
      store.gate = Completer();
      final run = expectLater(c.start(), throwsStateError);
      await pumpEventQueue();
      expect(c.state.history, hasLength(2));

      final left = s.leave();
      store.gate!.completeError(StateError('disk full'));
      await left;
      await run;
      expect(s.saved?.game.actions, ['pass']);
      expect(device.isAwake, isFalse);
      _ready(await s.playNew(level1Bot));
    });
  });

  group('the next opponent', () {
    test('is asked for once after New game on the table', () async {
      final s = session();
      _ready(await s.playNew(level1Bot));
      s.pickNextOpponent();
      expect((await s.leave()).pickNextOpponent, isTrue);

      _ready(await s.playNew(level1Bot));
      expect((await s.leave()).pickNextOpponent, isFalse);
    });
  });

  group('the screen', () {
    test('stays awake until the game is left', () async {
      final s = session();
      _ready(await s.playNew(level1Bot));
      expect(device.awake, [true]);
      await s.leave();
      expect(device.awake, [true, false]);
    });

    test('stays awake after the game while a download runs', () async {
      final models = FakeModelStore();
      final s = session(models: models);
      s.downloads.download(_model);
      _ready(await s.playNew(level1Bot));
      await s.leave();
      expect(device.isAwake, isTrue);
      await models.finish(_model);
      await pumpEventQueue();
      expect(device.isAwake, isFalse);
    });
  });

  group('the review of a hand', () {
    final last = greedyFirstHand.back(1);

    /// You make the last move of [last], unless [bot] does.
    Future<
      ({AppSession session, GameController game, List<FakeReviewRun> runs})
    >
    lastMove({Settings? settings, bool bot = false, FakeModelStore? models}) async {
      final opponent = models == null ? 'level1' : _model.id;
      final you = bot ? 1 - last.state.turn : last.state.turn;
      await games.save(
        SavedGame(
          seed: last.seed,
          players: [opponent, opponent]..[you] = 'human',
          actions: last.actions,
        ),
      );
      final runs = <FakeReviewRun>[];
      final s = fakeSession(
        device: device,
        models: models,
        games: games,
        settings: settings ?? Settings(),
        pacing: const InstantPacing(),
        reviewer: fakeReviewer(runs: runs),
      );
      await s.load();
      final c = _ready(await s.continueGame());
      return (session: s, game: c, runs: runs);
    }

    void finish(GameController c) =>
        c.act(actionFromId(greedyFirstHand.actions.last));

    test('starts when the hand ends', () async {
      final (:session, :game, :runs) = await lastMove();
      await game.start();
      expect(session.reviewer.progressOf(last.seed, 1), isNull);
      finish(game);
      await pumpEventQueue();
      expect(session.reviewer.progressOf(last.seed, 1), 0);
      runs.single.answer();
      await pumpEventQueue();
      expect(session.reviewer.reviewOf(last.seed, 1), isNotNull);
      expect(session.reviewer.tipsShown(last.seed, 1), isFalse);
    });

    test('is not made when the settings say so', () async {
      final (:session, :game, :runs) = await lastMove(
        settings: Settings(reviewHands: false),
      );
      await game.start();
      finish(game);
      await pumpEventQueue();
      expect(game.state.isHandOver, isTrue);
      expect(session.reviewer.progressOf(last.seed, 1), isNull);
      expect(runs, isEmpty);
    });

    test('is made of a hand that was over when the game is continued', () async {
      await games.save(
        SavedGame(
          seed: last.seed,
          players: ['human', 'level1'],
          actions: greedyFirstHand.actions,
        ),
      );
      final s = session();
      await s.load();
      _ready(await s.continueGame());
      expect(s.reviewer.progressOf(last.seed, 1), 0);
    });

    test("knows when a bot's moves were shown, also before the game was left "
        'and continued', () async {
      const seed = 3;
      final settings = Settings(showNeuralMoves: true);
      final runs = <FakeReviewRun>[];
      final s = fakeSession(
        device: device,
        games: games,
        settings: settings,
        seed: seed,
        pacing: const InstantPacing(),
        reviewer: fakeReviewer(runs: runs),
      );
      final c = _ready(await s.playNew(level1Bot));
      await c.start();
      c.act(const PassUpcard());
      await pumpEventQueue();
      await s.leave();
      settings.showNeuralMoves = false;
      final again = _ready(await s.continueGame());
      await again.start();
      for (var hand = 1; hand <= 2; hand++) {
        while (!again.state.isHandOver) {
          again.act(again.humanLegal.last);
          await pumpEventQueue();
        }
        runs.last.answer();
        await pumpEventQueue();
        expect(s.reviewer.reviewOf(seed, hand), isNotNull);
        expect(s.reviewer.tipsShown(seed, hand), hand == 1);
        if (again.state.phase == Phase.gameOver) return;
        await again.nextHand();
      }
    });

    test('waits while the opponent thinks', () async {
      final client = _SlowClient();
      final (:session, :game, :runs) = await lastMove(
        bot: true,
        models: ScriptedModelStore(
          installed: {_model.id},
          clients: {_model.id: client},
        ),
      );
      final run = game.start();
      await pumpEventQueue();
      expect(game.thinkingSeat, isNotNull);
      session.reviewer.add(
        SavedGame(
          seed: greedyGame.seed,
          players: ['human', 'level1'],
          actions: greedyGame.actions,
        ),
        handNo: 2,
      );
      await pumpEventQueue();
      expect(runs, isEmpty);

      client.gate.complete();
      await run;
      await pumpEventQueue();
      expect(runs, hasLength(1));
    });

    test('goes on when a game is left while the opponent thinks', () async {
      final client = _SlowClient();
      final (:session, :game, :runs) = await lastMove(
        bot: true,
        models: ScriptedModelStore(
          installed: {_model.id},
          clients: {_model.id: client},
        ),
      );
      final run = game.start();
      await pumpEventQueue();
      session.reviewer.add(
        SavedGame(
          seed: greedyGame.seed,
          players: ['human', 'level1'],
          actions: greedyGame.actions,
        ),
        handNo: 2,
      );
      await session.leave();
      await pumpEventQueue();
      expect(runs, hasLength(1));
      client.gate.complete();
      await run;
    });

    test('waits while a model loads', () async {
      final models = _SlowModelStore();
      final runs = <FakeReviewRun>[];
      final s = fakeSession(
        device: device,
        models: models,
        games: games,
        reviewer: fakeReviewer(runs: runs),
      );
      final start = s.playNew(_model);
      await pumpEventQueue();
      s.reviewer.add(
        SavedGame(
          seed: greedyGame.seed,
          players: ['human', 'level1'],
          actions: greedyGame.actions,
        ),
        handNo: 1,
      );
      await pumpEventQueue();
      expect(runs, isEmpty);
      models.gate.complete();
      _ready(await start);
      await pumpEventQueue();
      expect(runs, hasLength(1));
    });

    test('ends with the session', () async {
      final (:session, :game, :runs) = await lastMove();
      await game.start();
      finish(game);
      await pumpEventQueue();
      session.dispose();
      expect(runs.single.closed, isTrue);
      expect((await games.load())?.actions, greedyFirstHand.actions);
    });
  });

  test('a game that is ready after the session ended is not given', () async {
    final models = _SlowModelStore();
    final s = session(models: models);
    final start = s.playNew(_model);
    await pumpEventQueue();
    s.dispose();
    models.gate.complete();
    expect(await start, isNull);
    expect(device.awake, isEmpty);
  });

  test('a new game takes a random deal by default', () async {
    final s = fakeSession(device: device);
    final seeds = <int>{};
    for (var i = 0; i < 5; i++) {
      seeds.add(_ready(await s.playNew(level1Bot)).state.seed);
      await s.leave();
    }
    expect(seeds.length, greaterThan(1));
  });
}
