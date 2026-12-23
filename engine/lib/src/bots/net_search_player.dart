import 'dart:math';

import '../actions.dart';
import '../deal_results.dart';
import '../hand_deal.dart';
import '../net_hand.dart';
import '../player.dart';
import '../view.dart';
import 'net_player.dart';

/// Looks ahead with the network of [NetPlayer]: plays the network's best moves
/// out on [deals] imagined deals, the network choosing for both seats, and
/// takes the one with the best average chance to win the game. Another move
/// than the network's favourite only if it leads by more than [margin]
/// standard errors.
///
/// The same seed and position always give the same move.
final class NetSearchPlayer implements Player {
  /// Plays with the weights [net] and imagines the opponent's hands with
  /// [dealing], from [dealInputs] to [dealOutputs] numbers.
  NetSearchPlayer({
    required this.net,
    required this.dealing,
    required this.seed,
    this.deals = 60,
    this.margin = 1,
  }) : _bot = NetPlayer.withWeights(net) {
    if (deals < 2) {
      throw ArgumentError.value(deals, 'deals', 'a standard error needs 2');
    }
  }

  final NetWeights net;
  final NetWeights dealing;
  final int seed;
  final int deals;
  final double margin;
  final NetPlayer _bot;

  /// How many of the network's best moves are compared.
  static const _most = 4;

  /// Moves the network gives less chance than this are not compared.
  static const _leastChance = 0.01;

  @override
  String get name => 'neural-search';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      decideNow(view, legal);

  /// [decide], without waiting.
  Decision decideNow(PlayerView view, List<Action> legal) =>
      Decision(_actionOf(view, legal));

  Action _actionOf(PlayerView view, List<Action> legal) {
    final gin =
        legal.whereType<BigGin>().firstOrNull ??
        legal.whereType<Gin>().firstOrNull;
    if (gin != null) return gin;
    if (legal.length == 1) return legal.single;
    final moves = compared(view, legal);
    if (moves.length == 1) return moves.single;

    final results = _resultsPerDeal(view, legal, moves);
    var best = moves.first;
    var bestLead = 0.0;
    for (final (i, move) in moves.indexed.skip(1)) {
      var sum = 0;
      for (var deal = 0; deal < deals; deal++) {
        sum += results[i][deal] - results[0][deal];
      }
      final lead = sum / deals;
      if (lead > bestLead &&
          lead > margin * errorOfDifference(results[i], results[0])) {
        best = move;
        bestLead = lead;
      }
    }
    return best;
  }

  /// The moves of [legal] to play out, the network's favourite first: its best
  /// ones, and when a knock is legal always the best knock and the best
  /// discard, however sure the network is.
  List<Action> compared(PlayerView view, List<Action> legal) {
    final chances = _bot.chances(view, legal);
    double chance(Action move) => chances[move.id]!;
    final order = [...legal]..sort((a, b) => chance(b).compareTo(chance(a)));
    final moves = [
      for (final move in order.take(_most))
        if (chance(move) >= _leastChance) move,
    ];
    if (order.whereType<Knock>().firstOrNull case final knock?) {
      final discard = order.whereType<Discard>().first;
      for (final move in [knock, discard]) {
        if (!moves.contains(move)) moves.add(move);
      }
    }
    return moves;
  }

  /// For each of [moves], the chance to win the game ([winStepsAfter]) once it
  /// is played out, on each of the same deals.
  List<List<int>> _resultsPerDeal(
    PlayerView view,
    List<Action> legal,
    List<Action> moves,
  ) {
    final random = Random(
      seed * 100003 + view.handNo * 1009 + view.history.length,
    );
    final results = [for (final _ in moves) <int>[]];
    for (final (:hand, :stock) in imagineDeals(
      view,
      dealing,
      count: deals,
      random: random,
    )) {
      final start = FastHand.of(view, legal, opponent: hand, stock: stock);
      for (final (i, move) in moves.indexed) {
        final points = (start.copy()..play(netActionIndex(move))).playOut(
          net,
          view.seat,
        );
        results[i].add(winStepsAfter(points, view));
      }
    }
    return results;
  }
}
