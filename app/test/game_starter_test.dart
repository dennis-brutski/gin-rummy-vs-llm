import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_starter.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

import 'support/fake_model_store.dart';
import 'support/fake_pacing.dart';
import 'support/memory_added_models_file.dart';
import 'support/memory_decision_log.dart';

final _terse = testModels.firstWhere((m) => m.id == 'terse-0.8b');
final _chatty = testModels.firstWhere((m) => m.id == 'chatty-2b');

/// A [FakeModelStore] with every model installed that cannot load [broken].
class _BrokenModelStore extends FakeModelStore {
  _BrokenModelStore(this.broken)
    : super(installed: {for (final m in testModels) m.id});

  final ModelInfo broken;

  @override
  Future<LlmClient> open(ModelInfo m, {Set<String> alongside = const {}}) {
    if (m.id == broken.id) throw StateError('out of memory');
    return super.open(m, alongside: alongside);
  }
}

/// The controller of a start that must have worked; disposed after the test.
GameController _ready(StartResult result) {
  expect(result, isA<GameReady>());
  final c = (result as GameReady).controller;
  addTearDown(c.dispose);
  return c;
}

/// Plays a match to its end without the waits between moves.
Future<void> _playOut(GameController c) async {
  c.pause();
  for (var i = 0; i < 20000 && c.state.phase != Phase.gameOver; i++) {
    c.state.phase == Phase.handOver ? await c.nextHand() : await c.step();
  }
  expect(c.state.phase, Phase.gameOver);
}

/// A whole game whose last move is seat 0's, greedy on both sides.
Future<({int seed, List<String> actions})> _endedByYou() async {
  for (var seed = 1; ; seed++) {
    final actions = <String>[];
    var last = 1;
    await playGame(
      [GreedyPlayer(), GreedyPlayer()],
      seed,
      onDecision: (_, seat, _, d) {
        actions.add(d.action.id);
        last = seat;
      },
    );
    if (last == 0) return (seed: seed, actions: actions);
  }
}

/// The built-in bots as the player should meet them, but for the ones that
/// search, which are too slow for whole games.
final _bots = [(id: 'level1', player: isA<NetPlayer>())];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(NetAsset.net512.load);

  late MemoryDecisionLog log;
  late MemoryGameStore games;
  late Settings settings;
  late List<String?> loading;

  setUp(() {
    log = MemoryDecisionLog();
    games = MemoryGameStore();
    settings = Settings();
    loading = [];
  });

  GameStarter starter({
    FakeModelStore? models,
    ModelCatalog? catalog,
    int seed = 5,
  }) => GameStarter(
    models: models ?? FakeModelStore(installed: {_terse.id, _chatty.id}),
    catalog: catalog ?? builtInCatalog(),
    games: games,
    log: log,
    settings: () => settings,
    newSeed: () => seed,
    onLoading: (m) => loading.add(m?.id),
  );

  /// The decision log's lines of [type].
  List<Map<String, Object?>> logged(String type) => log.ofType(type);

  group('saved game', () {
    test('none', () async {
      expect(await starter().loadSaved(), isA<NoSavedGame>());
    });

    test('one to continue, described for Home', () async {
      await games.save(
        SavedGame(seed: 7, players: ['human', _terse.id], actions: ['pass']),
      );
      final saved = await starter().loadSaved();
      expect(saved, isA<ContinuableGame>());
      saved as ContinuableGame;
      expect(saved.game.seed, 7);
      expect(saved.detail, 'Hand 1 vs Terse 0.8B · you 0, Terse 0.8B 0');
      expect(await games.load(), isNotNull);
    });

    test('one that no longer replays is removed', () async {
      await games.save(
        SavedGame(seed: 7, players: ['human', 'level1'], actions: ['no move']),
      );
      expect(await starter().loadSaved(), isA<BrokenSavedGame>());
      expect(await games.load(), isNull);
    });
  });

  group('new game', () {
    test('against a bot: seats, seed and saved as it is played', () async {
      final c = _ready(await starter(seed: 3).startGame(level1Bot));
      expect(
        [for (final s in c.seats) s.participant.logName],
        ['You', level1Bot.label],
      );
      expect(
        [for (final s in c.seats) s.participant.logType],
        ['human', 'bot'],
      );
      expect(c.seats[0].player, isA<HumanPlayer>());
      expect(c.seats[1].player, isA<NetPlayer>());
      expect(c.state.seed, 3);
      expect(loading, isEmpty);

      await c.start();
      c.pause();
      c.act(const PassUpcard());
      await pumpEventQueue();
      final saved = (await games.load())!;
      expect(saved.seed, 3);
      expect(saved.players, ['human', 'level1']);
      expect(saved.actions, ['pass']);
    });

    test('against a model: the seed is also the player\'s', () async {
      final c = _ready(await starter().startGame(_terse));
      expect(
        [for (final s in c.seats) s.participant.logName],
        ['You', _terse.id],
      );
      expect(
        [for (final s in c.seats) s.participant.logType],
        ['human', 'local_llm'],
      );
      expect(c.state.seed, 5);
      final player = c.seats[1].player as LlmPlayer;
      expect(player.gameSeed, 5);
      expect(player.client.model, _terse.id);
      expect(loading, [_terse.id, null]);
    });

    test('a model answers in the mode set when the game starts', () async {
      final s = starter();
      settings = Settings(mode: AnswerMode.jsonAction);
      final c = _ready(await s.startGame(_chatty));
      expect((c.seats[1].player as LlmPlayer).mode, AnswerMode.jsonAction);
      expect((c.seats[1].player as LlmPlayer).withRules, isTrue);
    });

    test('a model with a fixed mode ignores the setting', () async {
      final m = testModels.firstWhere((x) => x.id == 'terse-0.8b');
      settings = Settings(mode: AnswerMode.jsonReason);
      final c = _ready(
        await starter(models: FakeModelStore(installed: {m.id})).startGame(m),
      );
      final player = c.seats[1].player as LlmPlayer;
      expect(player.mode, AnswerMode.score);
      expect(player.withRules, isFalse);
    });

    test('an added model plays with its own mode and rules', () async {
      const added = ModelInfo(
        id: 'hf://someone/Tiny-GGUF/Tiny.gguf',
        label: 'Tiny',
        uri: 'hf://someone/Tiny-GGUF/Tiny.gguf',
        approxMb: 100,
        mode: AnswerMode.score,
        withRules: false,
      );
      final catalog = builtInCatalog();
      await catalog.add(added);
      final models = FakeModelStore(installed: {added.id});
      final c = _ready(
        await starter(models: models, catalog: catalog).startGame(added),
      );
      expect(models.opened, [added.id]);
      final player = c.seats[1].player as LlmPlayer;
      expect(player.mode, AnswerMode.score);
      expect(player.withRules, isFalse);
    });

    test('a model no longer in the catalog is not loaded', () async {
      final models = FakeModelStore(installed: {'hf://gone/Gone-GGUF/x.gguf'});
      final result = await starter(models: models).startGame(
        const ModelInfo(
          id: 'hf://gone/Gone-GGUF/x.gguf',
          label: 'Gone',
          uri: 'hf://gone/Gone-GGUF/x.gguf',
          approxMb: 1,
        ),
      );
      expect(result, isA<ModelNotInstalled>());
      expect(models.opened, isEmpty);
    });

    test('a model that is not installed is not loaded', () async {
      final models = FakeModelStore();
      final result = await starter(models: models).startGame(_terse);
      expect(result, isA<ModelNotInstalled>());
      expect((result as ModelNotInstalled).id, _terse.id);
      expect(models.opened, isEmpty);
      expect(loading, isEmpty);
    });

    test('a model that fails to load gives the error', () async {
      final result = await starter(models: _BrokenModelStore(_terse))
          .startGame(_terse);
      expect(result, isA<ModelLoadFailed>());
      result as ModelLoadFailed;
      expect(result.model, _terse);
      expect('${result.error}', contains('out of memory'));
      expect(loading, [_terse.id, null]);
    });
  });

  test('its games wait with its pacing', () async {
    final pacing = SteppedPacing();
    final s = GameStarter(
      models: FakeModelStore(),
      catalog: builtInCatalog(),
      games: games,
      log: log,
      settings: () => settings,
      newSeed: () => 5,
      onLoading: (_) {},
      pacing: pacing,
    );
    final c = _ready(await s.startMatch(level1Bot, level1Bot));
    unawaited(c.start());
    await pumpEventQueue();
    expect(c.state.history, hasLength(1));
    expect(pacing.waits, [const Duration(milliseconds: 600)]);
  });

  for (final (:id, :player) in _bots) {
    final label = botById(id)!.label;
    group(label, () {
      test('a new game seats it without a model, and continues', () async {
        final models = FakeModelStore();
        final s = starter(models: models);
        final c = _ready(await s.startGame(botById(id)!));
        expect(c.seats[1].participant.logName, label);
        expect(c.seats[1].participant.logType, 'bot');
        expect(c.seats[1].player, player);

        await c.start();
        c.pause();
        c.act(const PassUpcard());
        await pumpEventQueue();
        expect((await games.load())!.players, ['human', id]);

        final saved = await s.loadSaved() as ContinuableGame;
        expect(saved.detail, 'Hand 1 vs $label · you 0, $label 0');
        final again = _ready(await s.continueGame(saved.game));
        expect(again.seats[1].participant.logName, label);
        expect(again.seats[1].participant.logType, 'bot');
        expect(again.seats[1].player, player);
        expect(again.state.history, hasLength(1));
        expect(models.opened, isEmpty);
        expect(loading, isEmpty);
      });

      test('a finished match against a model is logged', () async {
        final c = _ready(await starter().startMatch(_terse, botById(id)!));
        expect(c.seats[1].player, player);
        await _playOut(c);
        expect((await games.finished()).single.players, [_terse.id, id]);
        final end = logged('game').single;
        expect(end['game_id'], '5');
        expect(end['winner'], c.state.lastHand!.winner);
        expect(end['players'], [_terse.id, label]);
        expect(end['player_types'], ['local_llm', 'bot']);
        // Only the model's moves are decisions.
        expect({for (final d in logged('decision')) d['seat']}, {0});
      });
    });
  }

  group('continue', () {
    test('replays the moves with the saved seats and seed', () async {
      final c = _ready(
        await starter().continueGame(
          SavedGame(
            seed: 7,
            players: [_terse.id, 'human'],
            actions: ['pass', 'pass'],
          ),
        ),
      );
      expect(
        [for (final s in c.seats) s.participant.logType],
        ['local_llm', 'human'],
      );
      expect((c.seats[0].player as LlmPlayer).gameSeed, 7);
      expect(c.state.seed, 7);
      expect([for (final h in c.state.history) h.action.id], ['pass', 'pass']);
    });

    test('keeps the game id, so the earlier reasons are there', () async {
      final s = starter();
      final first = _ready(
        await s.continueGame(
          SavedGame(seed: 7, players: [_chatty.id, 'human'], actions: const []),
        ),
      )..pause();
      await first.step();
      expect(logged('decision').single['game_id'], '7');

      final saved = await s.loadSaved() as ContinuableGame;
      final again = _ready(await s.continueGame(saved.game));
      expect(again.steps, hasLength(2));
      expect(again.steps.last.decision?.reason, 'fake reason');
    });

    test('a model gone from the phone or the catalog is missing', () async {
      final models = FakeModelStore(installed: {'old-model'});
      for (final id in [_terse.id, 'old-model']) {
        final result = await starter(models: models).continueGame(
          SavedGame(seed: 7, players: ['human', id], actions: const []),
        );
        expect(result, isA<ModelNotInstalled>());
        expect((result as ModelNotInstalled).id, id);
      }
      expect(models.opened, isEmpty);
    });
  });

  // Built in once; a saved game may still name them.
  for (final removed in ['qwen3-0.6b', 'greedy']) {
    group('$removed, removed from the catalog:', () {
      test('a saved game against it is described by its id', () async {
        await games.save(
          SavedGame(seed: 7, players: ['human', removed], actions: ['pass']),
        );
        final saved = await starter().loadSaved() as ContinuableGame;
        expect(saved.detail, 'Hand 1 vs $removed · you 0, $removed 0');
      });

      test('continuing that game finds it missing, even if on the phone', () async {
        final models = FakeModelStore(installed: {removed, _terse.id});
        final result = await starter(models: models).continueGame(
          SavedGame(seed: 7, players: ['human', removed], actions: ['pass']),
        );
        expect(result, isA<ModelNotInstalled>());
        expect((result as ModelNotInstalled).id, removed);
        expect(models.opened, isEmpty);
      });
    });
  }

  group('match', () {
    test('two models stay loaded together, on the same seed', () async {
      final c = _ready(await starter().startMatch(_terse, _chatty));
      expect(
        [for (final s in c.seats) s.participant.logName],
        [_terse.id, _chatty.id],
      );
      expect(
        [for (final s in c.seats) s.participant.logType],
        ['local_llm', 'local_llm'],
      );
      expect(c.state.seed, 5);
      for (final s in c.seats) {
        final player = s.player as LlmPlayer;
        expect(player.gameSeed, 5);
        expect((player.client as FakeAppLlmClient).unloaded, isFalse);
      }
      expect(loading, [_terse.id, null, _chatty.id, null]);
    });

    test('a model against itself is loaded once', () async {
      final models = FakeModelStore(installed: {_terse.id});
      final c = _ready(await starter(models: models).startMatch(_terse, _terse));
      expect(
        [for (final s in c.seats) s.participant.logName],
        [_terse.id, _terse.id],
      );
      expect(models.opened, [_terse.id]);
    });

    test('leaves the saved game alone and is kept once finished', () async {
      await games.save(
        SavedGame(seed: 9, players: ['human', 'level1'], actions: const []),
      );
      final c = _ready(await starter().startMatch(level1Bot, _terse));
      expect(c.seats[0].player, isA<NetPlayer>());
      c.pause();
      await c.step();
      expect((await games.load())?.seed, 9);

      await _playOut(c);
      expect((await games.load())?.seed, 9);
      final finished = (await games.finished()).single;
      expect(finished.seed, 5);
      expect(finished.players, ['level1', _terse.id]);
      final end = logged('game').single;
      expect(end['game_id'], '5');
      expect(end['player_types'], ['bot', 'local_llm']);
    });

    test('nothing is loaded when one of the models is missing', () async {
      final models = FakeModelStore(installed: {_terse.id});
      final result = await starter(models: models).startMatch(_terse, _chatty);
      expect(result, isA<ModelNotInstalled>());
      expect((result as ModelNotInstalled).id, _chatty.id);
      expect(models.opened, isEmpty);
    });

    test('a second model that fails to load gives its error', () async {
      final result = await starter(models: _BrokenModelStore(_chatty))
          .startMatch(_terse, _chatty);
      expect(result, isA<ModelLoadFailed>());
      expect((result as ModelLoadFailed).model, _chatty);
    });
  });

  group('the files keep their form', () {
    test('a saved game against a model', () async {
      final c = _ready(await starter().startGame(_terse));
      await c.start();
      c.pause();
      c.act(const PassUpcard());
      await pumpEventQueue();
      expect(
        jsonEncode((await games.load())!.toJson()),
        '{"seed":5,"players":["human","terse-0.8b"],"actions":["pass"]}',
      );
    });

    test('the game line names the network of each bot', () async {
      final (:seed, :actions) = await _endedByYou();
      final c = _ready(
        await starter().continueGame(
          SavedGame(
            seed: seed,
            players: ['human', 'level3'],
            actions: actions.sublist(0, actions.length - 1),
          ),
        ),
      );
      await c.start();
      c.pause();
      expect(logged('game'), isEmpty);
      c.act(c.humanLegal.firstWhere((a) => a.id == actions.last));
      await pumpEventQueue();
      expect(c.state.phase, Phase.gameOver);
      expect(logged('game').single['networks'], [null, 'net1024-r4']);
      final game = (await log.records()).single as LoggedGame;
      expect(game.networks, [null, 'net1024-r4']);
    });

    test('a model has no network in the game line', () async {
      final c = _ready(await starter().startMatch(level1Bot, _terse));
      await _playOut(c);
      expect(logged('game').single['networks'], ['net512-r1', null]);
    });

    test('the log lines of a match of a bot against a model', () async {
      final c = _ready(await starter().startMatch(level1Bot, _terse));
      await _playOut(c);
      expect(
        jsonEncode(logged('game').single),
        startsWith(
          '{"type":"game","game_id":"5","seed":5,'
          '"players":["${level1Bot.label}","terse-0.8b"],'
          '"player_types":["bot","local_llm"],"winner":',
        ),
      );
      expect(logged('decision').first['model'], 'terse-0.8b');
      expect(logged('decision').first['player_type'], 'local_llm');
    });
  });
}
