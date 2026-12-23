import 'dart:async';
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
/// Decides exactly as `NetSearchPlayer(seed: seed, ...)` does.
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
    final look = await lookAhead(view, legal, stop: Completer<void>().future);
    return Decision(look!.move);
  }

  /// What the engine's [NetSearchPlayer.lookAhead] finds. Once [stop]
  /// completes, the work ends within a part of a round and the answer is null.
  Future<LookAhead?> lookAhead(
    PlayerView view,
    List<Action> legal, {
    required Future<void> stop,
  }) async {
    if (legal.length == 1) {
      return (move: legal.single, winChances: const <Action, double>{});
    }
    var stopped = false;
    Isolate? isolate;
    unawaited(
      stop.then((_) {
        stopped = true;
        isolate?.kill(priority: Isolate.immediate);
      }),
    );
    final bot = (
      net: await loadNeuralWeights(),
      dealing: await _loadDealing(),
      seed: seed,
      deals: deals,
      mostDeals: mostDeals,
    );
    if (stopped) return null;
    final port = ReceivePort();
    try {
      isolate = await Isolate.spawn(
        _lookAhead,
        (answer: port.sendPort, bot: bot, view: view, legal: legal),
        onError: port.sendPort,
        onExit: port.sendPort,
      );
      if (stopped) isolate.kill(priority: Isolate.immediate);
      return switch (await port.first) {
        final LookAhead look when !stopped => look,
        [final Object error, final Object? trace] => throw RemoteError(
          '$error',
          '$trace',
        ),
        _ => null, // It was stopped: only its exit was told.
      };
    } finally {
      port.close();
    }
  }

  // Static, so that the isolate gets a copy of these values and no more.
  static Future<void> _lookAhead(
    ({
      SendPort answer,
      ({NetWeights net, NetWeights dealing, int seed, int deals, int mostDeals})
      bot,
      PlayerView view,
      List<Action> legal,
    })
    work,
  ) async {
    final bot = work.bot;
    final look = await NetSearchPlayer(
      net: bot.net,
      dealing: bot.dealing,
      seed: bot.seed,
      deals: bot.deals,
      mostDeals: bot.mostDeals,
      cores: max(1, Platform.numberOfProcessors - 1),
    ).lookAhead(work.view, work.legal);
    Isolate.exit(work.answer, look);
  }
}
