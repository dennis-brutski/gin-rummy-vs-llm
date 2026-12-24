import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/app_session.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_starter.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_llm/gin_llm.dart';

import 'support/fake_app_session.dart';
import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/memory_added_models_file.dart';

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

/// The controller of a start that must have worked; disposed after the test.
GameController _ready(StartResult? result) {
  expect(result, isA<GameReady>());
  final c = (result! as GameReady).controller;
  addTearDown(c.dispose);
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(NetAsset.neuralBot.load);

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
      final c = _ready(await s.playNew(neuralBot));
      expect(c.state.seed, 3);

      expect(await s.playNew(neuralBot), isNull);
      expect(await s.watch(neuralBot, neuralBot), isNull);
      await s.leave();
      _ready(await s.playNew(neuralBot));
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
      _ready(await s.playNew(neuralBot));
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
      _ready(await s.playNew(neuralBot));
    });

    test('there is nothing to continue without a saved game', () async {
      final s = session();
      await s.load();
      expect(await s.continueGame(), isNull);
      _ready(await s.playNew(neuralBot));
    });
  });

  group('the saved game', () {
    test('is offered once loaded, and continued', () async {
      await save('neural');
      final s = session();
      var changes = 0;
      s.addListener(() => changes++);
      expect(await s.load(), isA<ContinuableGame>());
      expect(s.saved?.detail, 'Hand 1 vs Neural bot · you 0, Neural bot 0');
      expect(changes, greaterThan(0));
      final c = _ready(await s.continueGame());
      expect((c.state.seed, c.state.history.length), (7, 1));
    });

    test('is dropped when it no longer replays', () async {
      await games.save(
        SavedGame(seed: 7, players: ['human', 'neural'], actions: ['no move']),
      );
      final s = session();
      expect(await s.load(), isA<BrokenSavedGame>());
      expect(s.saved, isNull);
      expect(await games.load(), isNull);
    });

    test('is read again when a played game is left', () async {
      final s = session();
      await s.load();
      _ready(await s.playNew(neuralBot));
      await save('neural');
      expect(s.saved, isNull);
      await s.leave();
      expect(s.saved?.game.seed, 7);
    });

    test('leaving tells when it was dropped', () async {
      final s = session();
      _ready(await s.playNew(neuralBot));
      await games.save(
        SavedGame(seed: 7, players: ['human', 'neural'], actions: ['no move']),
      );
      expect((await s.leave()).savedGameDropped, isTrue);
    });

    test('stays as it is when a match is watched', () async {
      await save('neural');
      final s = session();
      await s.load();
      final before = s.saved;
      _ready(await s.watch(neuralBot, builtInBots[1]));
      expect((await s.leave()).savedGameDropped, isFalse);
      expect(s.saved, same(before));
    });
  });

  group('the next opponent', () {
    test('is asked for once after New game on the table', () async {
      final s = session();
      _ready(await s.playNew(neuralBot));
      s.pickNextOpponent();
      expect((await s.leave()).pickNextOpponent, isTrue);

      _ready(await s.playNew(neuralBot));
      expect((await s.leave()).pickNextOpponent, isFalse);
    });
  });

  group('the screen', () {
    test('stays awake until the game is left', () async {
      final s = session();
      _ready(await s.playNew(neuralBot));
      expect(device.awake, [true]);
      await s.leave();
      expect(device.awake, [true, false]);
    });

    test('stays awake after the game while a download runs', () async {
      final models = FakeModelStore();
      final s = session(models: models);
      s.downloads.download(_model);
      _ready(await s.playNew(neuralBot));
      await s.leave();
      expect(device.isAwake, isTrue);
      await models.finish(_model);
      await pumpEventQueue();
      expect(device.isAwake, isFalse);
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
      seeds.add(_ready(await s.playNew(neuralBot)).state.seed);
      await s.leave();
    }
    expect(seeds.length, greaterThan(1));
  });
}
