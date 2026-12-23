import 'dart:isolate';
import 'dart:math';

import '../actions.dart';
import '../deal_results.dart';
import '../guess_layout.dart';
import '../hand_deal.dart';
import '../net_weights.dart';
import '../player.dart';
import '../rollout.dart';
import '../rollout_moves.dart';
import '../seat_knowledge.dart';
import '../view.dart';
import 'net_player.dart';

/// Looks ahead with the network of [NetPlayer]: plays the network's best moves
/// out on [deals] imagined deals, the network choosing for both seats, and
/// takes the one with the best average chance to win the game. While moves are
/// too close to call it doubles the deals, up to [mostDeals]; a move more than
/// [margin] standard errors behind the best drops out.
///
/// The same seed and position always give the same move, on any number of
/// [cores].
final class NetSearchPlayer implements Player {
  /// Plays with the weights [net] and imagines the opponent's hands with
  /// [dealing], from [dealInputs] to [dealOutputs] numbers.
  NetSearchPlayer({
    required this.net,
    required this.dealing,
    required this.seed,
    this.deals = 60,
    this.mostDeals = 960,
    this.margin = 1.5,
    this.cores = 1,
  }) : _bot = NetPlayer.withWeights(net) {
    if (deals < 2) {
      throw ArgumentError.value(deals, 'deals', 'a standard error needs 2');
    }
    if (mostDeals < deals) {
      throw ArgumentError.value(mostDeals, 'mostDeals', 'less than deals');
    }
  }

  final NetWeights net;
  final NetWeights dealing;
  final int seed;
  final int deals;
  final int mostDeals;
  final double margin;

  /// How many isolates play the deals out at the same time; with 1 it all
  /// happens in the caller's isolate.
  final int cores;
  final NetPlayer _bot;

  /// How many of the network's best moves are compared.
  static const _most = 4;

  /// Moves the network gives less chance than this are not compared.
  static const _leastChance = 0.01;

  @override
  String get name => 'neural-search';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      Decision(await _actionOf(view, legal));

  Future<Action> _actionOf(PlayerView view, List<Action> legal) async {
    final gin =
        legal.whereType<BigGin>().firstOrNull ??
        legal.whereType<Gin>().firstOrNull;
    if (gin != null) return gin;
    if (legal.length == 1) return legal.single;
    final moves = compared(view, legal);
    if (moves.length == 1) return moves.single;

    final seen = SeatKnowledge.of(view);
    // The moves still in the race, with their results on the same deals.
    var left = [for (final move in moves) (move: move, results: <int>[])];
    var played = 0;
    while (true) {
      final count = played == 0 ? deals : min(played, mostDeals - played);
      final round = await _round(
        seen,
        legal,
        [for (final m in left) m.move],
        played,
        count,
      );
      for (final (i, m) in left.indexed) {
        m.results.addAll(round[i]);
      }
      played += count;
      // The network's favourite of equal moves: they are in its order.
      final best = left.reduce((a, b) => b.results.sum > a.results.sum ? b : a);
      if (played == mostDeals) return best.move;
      left = [
        for (final m in left)
          if (m == best ||
              (best.results.sum - m.results.sum) / played <=
                  margin * errorOfDifference(best.results, m.results))
            m,
      ];
      if (left.length == 1) return best.move;
    }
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

  /// [_resultsPerDeal], shared out over the [cores].
  Future<List<List<int>>> _round(
    SeatKnowledge seen,
    List<Action> legal,
    List<Action> moves,
    int from,
    int count,
  ) async {
    if (cores == 1) return _resultsPerDeal(seen, legal, moves, from, count);
    // Small parts, taken by whichever core is free: a phone's cores are not
    // equally fast.
    final size = (count / (cores * 2)).ceil();
    final parts = List.filled((count / size).ceil(), const <List<int>>[]);
    var next = 0;
    Future<void> work() async {
      while (next < parts.length) {
        final part = next++;
        final start = part * size;
        parts[part] = await Isolate.run(
          () => _resultsPerDeal(
            seen,
            legal,
            moves,
            from + start,
            min(size, count - start),
          ),
        );
      }
    }

    await Future.wait([for (var i = 0; i < cores; i++) work()]);
    return [
      for (var i = 0; i < moves.length; i++) [for (final p in parts) ...p[i]],
    ];
  }

  /// For each of [moves], the chance to win the game ([winStepsAfter]) once it
  /// is played out, on each of the same [count] deals from number [from] on.
  List<List<int>> _resultsPerDeal(
    SeatKnowledge seen,
    List<Action> legal,
    List<Action> moves,
    int from,
    int count,
  ) {
    final view = seen.view;
    // Each deal has its own random numbers, so any core can play it.
    final dealer = ViewDealer(
      seen,
      dealing,
      seed: seed * 100003 + view.handNo * 1009 + view.history.length,
    );
    final results = [for (final _ in moves) <int>[]];
    final choose = netMoves(net);
    for (var deal = from; deal < from + count; deal++) {
      final (:hand, :stock) = dealer.deal(deal);
      final start = FastHand.of(
        seen,
        legal,
        opponent: hand,
        stock: stock,
        forNetwork: true,
      );
      for (final (i, move) in moves.indexed) {
        final points = (start.copy()..play(netActionIndex(move))).playOut(
          choose,
          view.seat,
        );
        results[i].add(winStepsAfter(points, view));
      }
    }
    return results;
  }
}

extension on List<int> {
  int get sum => fold(0, (a, b) => a + b);
}
