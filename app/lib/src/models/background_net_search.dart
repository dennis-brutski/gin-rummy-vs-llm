import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

import 'hand_deal_net.dart';
import 'neural_bot.dart';

/// The engine's [NetSearchPlayer] with the Neural bot's network, thinking in a
/// background isolate so the screen does not freeze while it plays its moves
/// out. Shares the work over all processor cores but one, which is left to
/// the screen.
///
/// Decides exactly as `NetSearchPlayer(seed: seed, ...).decide` does.
/// Without [seed], each instance takes a random one. Reads the dealing
/// network's weights when it first has a choice to make.
final class BackgroundNetSearch implements Player {
  BackgroundNetSearch({
    int? seed,
    this.deals = 60,
    this.mostDeals = 960,
    this._loadDealing = loadDealWeights,
  }) : seed = seed ?? Random().nextInt(1 << 31);

  final int seed;
  final int deals;
  final int mostDeals;
  final Future<NetWeights> Function() _loadDealing;

  @override
  String get name => 'neural-search';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    if (legal.length == 1) return Decision(legal.single);
    final net = await loadNeuralWeights();
    final dealing = await _loadDealing();
    return _decide(
      (
        net: net,
        dealing: dealing,
        seed: seed,
        deals: deals,
        mostDeals: mostDeals,
      ),
      view,
      legal,
    );
  }

  // Static, so that the isolate gets a copy of these values and no more.
  static Future<Decision> _decide(
    ({NetWeights net, NetWeights dealing, int seed, int deals, int mostDeals})
    bot,
    PlayerView view,
    List<Action> legal,
  ) => Isolate.run(
    () => NetSearchPlayer(
      net: bot.net,
      dealing: bot.dealing,
      seed: bot.seed,
      deals: bot.deals,
      mostDeals: bot.mostDeals,
      cores: max(1, Platform.numberOfProcessors - 1),
    ).decide(view, legal),
  );
}
