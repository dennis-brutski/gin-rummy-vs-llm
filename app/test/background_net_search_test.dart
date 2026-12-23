import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/background_net_search.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/hand_deal_net.dart';
import 'package:gin_app/src/models/neural_bot.dart';
import 'package:gin_engine/gin_engine.dart';

/// The dealing network, read from its file, without the app's asset list.
Future<NetWeights> _dealing() async => NetWeights.fromBytes(
  File(handDealAsset).readAsBytesSync(),
  inputs: dealInputs,
  outputs: dealOutputs,
);

/// The first position of [seed]'s game that needs the search.
(PlayerView, List<Action>) _position(NetSearchPlayer player, int seed) {
  var s = newGame(seed);
  while (true) {
    final view = viewFor(s, s.turn);
    final legal = legalActions(s);
    if (legal.length > 1 && player.compared(view, legal).length > 1) {
      return (view, legal);
    }
    s = apply(s, newNeuralPlayer().decideNow(view, legal).action);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadNeuralWeights);

  test(
    'the dealing weights load from the app, once, after a failure too',
    () async {
      await expectLater(
        loadDealWeights(_EmptyBundle()),
        throwsA(isA<FlutterError>()),
      );
      final weights = await loadDealWeights();
      expect(weights.layers, hasLength(3));
      expect(weights.layers.last.b, hasLength(dealOutputs));
      expect(await loadDealWeights(), same(weights));
    },
  );

  test('decides as NetSearchPlayer does, while the screen goes on', () async {
    final engine = NetSearchPlayer(
      net: await loadNeuralWeights(),
      dealing: await _dealing(),
      seed: 11,
      deals: 20,
      mostDeals: 40,
    );
    final (view, legal) = _position(engine, 4);
    var ticks = 0;
    final timer = Timer.periodic(
      const Duration(milliseconds: 5),
      (_) => ticks++,
    );
    addTearDown(timer.cancel);
    final d = await BackgroundNetSearch(
      seed: 11,
      deals: 20,
      mostDeals: 40,
      loadDealing: _dealing,
    ).decide(view, legal);
    expect(ticks, greaterThan(3));
    expect(d.action, (await engine.decide(view, legal)).action);
  });

  test('the bot of the catalog searches with 60 to 960 deals', () {
    final player = botById('neural-search')!.newPlayer();
    expect(
      player,
      isA<BackgroundNetSearch>()
          .having((p) => p.deals, 'deals', 60)
          .having((p) => p.mostDeals, 'mostDeals', 960)
          .having((p) => p.name, 'name', 'neural-search'),
    );
  });

  test('a single legal move is the answer, without loading weights', () async {
    final s = newGame(4);
    const only = PassUpcard();
    final d = await BackgroundNetSearch(
      seed: 1,
      loadDealing: () => throw StateError('loaded'),
    ).decide(viewFor(s, s.turn), [only]);
    expect(d.action, only);
  });
}

/// A bundle without any asset.
class _EmptyBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw FlutterError('no $key');
}
