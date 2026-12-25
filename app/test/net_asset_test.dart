import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_engine/gin_engine.dart';

/// A second [NetAsset] of the same file, with nothing loaded yet.
NetAsset _fresh(NetAsset asset) =>
    NetAsset(asset.path, inputs: asset.inputs, outputs: asset.outputs);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (what, asset, inputs, outputs) in [
    ("the Neural bot's network", NetAsset.neuralBot, netInputs, netOutputs),
    ('the guessing network', NetAsset.handGuess, guessInputs, guessOutputs),
    ('the dealing network', NetAsset.handDeal, dealInputs, dealOutputs),
    ("the Mega bot's moves", NetAsset.megaMoves, netInputs, netOutputs),
    ("the Mega bot's playouts", NetAsset.megaPlayouts, netInputs, netOutputs),
  ]) {
    group(what, () {
      test('loads from the app, once, with the sizes of the engine', () async {
        final weights = await asset.load();
        final layers = weights.toLayers();
        final (:w, :b) = layers.first;
        expect(w.length ~/ b.length, inputs);
        expect(layers.last.b, hasLength(outputs));
        expect(weights.forward(Float64List(inputs)), hasLength(outputs));
        expect(await asset.load(), same(weights));
        expect(asset.loaded, same(weights));
      });

      test('can be tried again after a failed load', () async {
        final fresh = _fresh(asset);
        for (final bundle in [_EmptyBundle(), _ThrowingBundle()]) {
          await expectLater(fresh.load(bundle), throwsA(isA<FlutterError>()));
          expect(() => fresh.loaded, throwsStateError);
        }
        expect(await fresh.load(), same(fresh.loaded));
      });

      test('asked for before it is loaded, gives a clear error', () {
        expect(
          () => _fresh(asset).loaded,
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              '${asset.path} is not loaded yet',
            ),
          ),
        );
      });
    });
  }

  test('two loads at the same time read the file once', () async {
    final asset = _fresh(NetAsset.neuralBot);
    final bundle = _CountingBundle();
    final [a, b] = await Future.wait([asset.load(bundle), asset.load(bundle)]);
    expect(a, same(b));
    expect(bundle.reads, 1);
  });

  test('reads the numbers in another isolate', () async {
    final asset = _fresh(NetAsset.neuralBot);
    // A timer set when the bytes are there fires before the load ends only if
    // the reading leaves this isolate free.
    final bundle = _TimedBundle();
    await asset.load(bundle);
    expect(bundle.fired, isTrue);
  });

  test('the Neural bot plays a whole game against Greedy, all legal', () async {
    await NetAsset.neuralBot.load();
    final neural = botById('neural')!.newPlayer();
    expect(neural, isA<NetPlayer>());
    // playGame throws a StateError on an illegal move.
    final record = await playGame([neural, GreedyPlayer()], 7);
    expect(record.winner, isNotNull);
  });

  test('the guess of a real view: the hidden cards add up', () async {
    final weights = await NetAsset.handGuess.load();
    final s = newGame(3);
    final view = viewFor(s, 1);
    final chances = guessChances(view, weights);
    final hidden = chances.values.reduce((a, b) => a + b);
    expect(hidden, closeTo(10, 1e-6));
  });
}

/// A bundle without any asset.
class _EmptyBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw FlutterError('no $key');
}

/// A bundle that fails before it gives a future.
class _ThrowingBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) => throw FlutterError('no $key');
}

/// The app's own bundle, counting what is read.
class _CountingBundle extends CachingAssetBundle {
  int reads = 0;

  @override
  Future<ByteData> load(String key) {
    reads++;
    return rootBundle.load(key);
  }
}

/// The app's own bundle, which sets a timer when it has read.
class _TimedBundle extends CachingAssetBundle {
  bool fired = false;

  @override
  Future<ByteData> load(String key) async {
    final data = await rootBundle.load(key);
    Timer.run(() => fired = true);
    return data;
  }
}
