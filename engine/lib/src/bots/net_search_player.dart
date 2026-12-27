import 'dart:async';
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
import '../win_chances.dart';
import '../workers.dart';
import 'net_player.dart';

/// What [NetSearchPlayer.lookAhead] found: the move it plays, and the chance to
/// win the game (0 to 1) after each move it compared, in the network's order.
/// There are none when it had nothing to compare.
typedef LookAhead = ({Action move, Map<Action, double> winChances});

/// Thrown by [NetSearchPlayer.lookAhead] when it was stopped.
final class SearchStopped implements Exception {
  const SearchStopped();

  @override
  String toString() => 'The search was stopped';
}

/// Deals to play [moves] out on: [count] of them, from number [from] on.
typedef DealsPart = ({
  SeatKnowledge seen,
  List<Action> legal,
  List<Action> moves,
  int from,
  int count,
});

/// Plays the deals of a part out: for each of its moves, the chance to win the
/// game ([winStepsAfter]) after each deal, from number `from` on.
typedef DealsWork = List<List<int>> Function(DealsPart part);

/// Looks ahead with the network of [NetPlayer]: plays the network's best moves
/// out on [deals] imagined deals, the network choosing for both seats, and
/// takes the one with the best average chance to win the game. While moves are
/// too close to call it doubles the deals, up to [mostDeals]; a move more than
/// [margin] standard errors behind the best drops out.
///
/// The same seed and position always give the same move, on any number of
/// [cores].
final class NetSearchPlayer implements Player {
  /// Picks the moves to compare with the weights [net], plays them out with
  /// [playouts] (the same ones by default; smaller ones are faster) and imagines
  /// the opponent's hands with [dealing], from [dealInputs] to [dealOutputs]
  /// numbers. [work] plays the deals out instead, with networks, a table and a
  /// seed of its own; with more [cores] it must be one that an isolate can be
  /// sent.
  NetSearchPlayer({
    required this.net,
    required this.dealing,
    required this.seed,
    this.deals = defaultDeals,
    this.mostDeals = defaultMostDeals,
    this.margin = 1.5,
    this.mostMoves = 4,
    this.leastChance = 0.01,
    this.cores = 1,
    NetWeights? playouts,
    WinChances? table,
    this.work,
  }) : playouts = playouts ?? net,
       table = table ?? WinChances.careful,
       _bot = NetPlayer.withWeights(net) {
    if (deals < 2) {
      throw ArgumentError.value(deals, 'deals', 'a standard error needs 2');
    }
    if (mostDeals < deals) {
      throw ArgumentError.value(mostDeals, 'mostDeals', 'less than deals');
    }
  }

  /// The strongest settings: more deals and more moves than the defaults, and
  /// the chances to win between two strong players. Slow.
  NetSearchPlayer.mega({
    required NetWeights net,
    required NetWeights dealing,
    required int seed,
    int cores = 1,
    DealsWork? work,
  }) : this(
         net: net,
         dealing: dealing,
         seed: seed,
         deals: 120,
         mostDeals: 1920,
         margin: 2,
         mostMoves: 8,
         leastChance: 0.001,
         table: WinChances.neural,
         cores: cores,
         work: work,
       );

  static const defaultDeals = 60;
  static const defaultMostDeals = 960;

  final NetWeights net;
  final NetWeights playouts;
  final NetWeights dealing;
  final int seed;
  final int deals;
  final int mostDeals;
  final double margin;

  /// How many of the network's best moves are compared.
  final int mostMoves;

  /// Moves the network gives less chance than this are not compared.
  final double leastChance;

  /// The chance to win the game from each score.
  final WinChances table;

  /// How many isolates play the deals out at the same time; with 1 it all
  /// happens in the caller's isolate, unless the search can be stopped. They are started for one decision, get the
  /// networks once and end with it.
  final int cores;

  /// What plays the deals out; null for the playouts in Dart.
  final DealsWork? work;
  final NetPlayer _bot;

  @override
  String get name => 'neural-search';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      Decision((await lookAhead(view, legal)).move);

  /// The move [decide] plays, with what it knows about the moves it compared.
  ///
  /// Once [stop] completes, the search ends at once and this throws
  /// [SearchStopped]. With a [stop] the deals are always played out in other
  /// isolates, so that the caller's is free to complete it.
  Future<LookAhead> lookAhead(
    PlayerView view,
    List<Action> legal, {
    Future<void>? stop,
  }) async {
    final gin =
        legal.whereType<BigGin>().firstOrNull ??
        legal.whereType<Gin>().firstOrNull;
    if (gin != null) return (move: gin, winChances: const <Action, double>{});
    final moves = legal.length == 1 ? legal : compared(view, legal);
    if (moves.length == 1) return (move: moves.single, winChances: const <Action, double>{});

    final seen = SeatKnowledge.of(view);
    final work =
        this.work ?? _resultsPerDeal(playouts, dealing, table, seed);
    if (cores == 1 && stop == null) return _compare(seen, legal, moves, (part) async => work(part));
    final workers = Workers(cores, work);
    var stopped = false;
    unawaited(
      stop?.then((_) {
        stopped = true;
        return workers.stop();
      }),
    );
    try {
      return await _compare(
        seen,
        legal,
        moves,
        (part) => _share(part, workers),
      );
    } catch (_) {
      // Stopped workers fail whoever waits for them.
      if (stopped) throw const SearchStopped();
      rethrow;
    } finally {
      await workers.stop();
    }
  }

  /// Plays [moves] out with [play] until one is best.
  Future<LookAhead> _compare(
    SeatKnowledge seen,
    List<Action> legal,
    List<Action> moves,
    Future<List<List<int>>> Function(DealsPart part) play,
  ) async {
    // The moves still in the race, with their results on the same deals.
    final all = [for (final move in moves) (move: move, results: <int>[])];
    var left = all;
    var played = 0;
    while (true) {
      final count = played == 0 ? deals : min(played, mostDeals - played);
      final part = (
        seen: seen,
        legal: legal,
        moves: [for (final m in left) m.move],
        from: played,
        count: count,
      );
      final round = await play(part);
      for (final (i, m) in left.indexed) {
        m.results.addAll(round[i]);
      }
      played += count;
      // The network's favourite of equal moves: they are in its order.
      final best = left.reduce((a, b) => b.results.sum > a.results.sum ? b : a);
      left = [
        for (final m in left)
          if (m == best ||
              (best.results.sum - m.results.sum) / played <=
                  margin * errorOfDifference(best.results, m.results))
            m,
      ];
      if (left.length == 1 || played == mostDeals) {
        return (
          move: best.move,
          winChances: {
            for (final m in all) m.move: _winChance(m.results, best.results),
          },
        );
      }
    }
  }

  /// The chance to win after a move with these [results]: as far behind the
  /// [best] move as it was on the deals both were played on, for a move that
  /// dropped out early saw only the first of them.
  static double _winChance(List<int> results, List<int> best) {
    final behind =
        (best.take(results.length).sum - results.sum) / results.length;
    final chance = best.sum / best.length - max(0, behind);
    return max(0, chance) / WinChances.certain;
  }

  /// The moves of [legal] to play out, the network's favourite first: its best
  /// ones, and when a knock is legal always the best knock and the best
  /// discard, however sure the network is.
  List<Action> compared(PlayerView view, List<Action> legal) {
    final chances = _bot.chances(view, legal);
    double chance(Action move) => chances[move.id]!;
    final order = [...legal]..sort((a, b) => chance(b).compareTo(chance(a)));
    final moves = [
      for (final move in order.take(mostMoves))
        if (chance(move) >= leastChance) move,
    ];
    if (order.whereType<Knock>().firstOrNull case final knock?) {
      final discard = order.whereType<Discard>().first;
      for (final move in [knock, discard]) {
        if (!moves.contains(move)) moves.add(move);
      }
    }
    return moves;
  }

  /// [_resultsPerDeal] of a [round], shared out over the [workers].
  Future<List<List<int>>> _share(
    DealsPart round,
    Workers<DealsPart, List<List<int>>> workers,
  ) async {
    final (:seen, :legal, :moves, :from, :count) = round;
    // Small parts, taken by whichever core is free: a phone's cores are not
    // equally fast.
    final size = (count / (cores * 2)).ceil();
    final parts = await workers.answers([
      for (var start = 0; start < count; start += size)
        (
          seen: seen,
          legal: legal,
          moves: moves,
          from: from + start,
          count: min(size, count - start),
        ),
    ]);
    return [
      for (var i = 0; i < moves.length; i++) [for (final p in parts) ...p[i]],
    ];
  }

  /// The seed of the [ViewDealer] that imagines the deals for [view], for a
  /// player with this [seed].
  static int dealSeed(int seed, PlayerView view) =>
      seed * 100003 + view.handNo * 1009 + view.history.length;

  /// The [DealsWork] in Dart.
  ///
  /// Static, so that a worker gets a copy of these arguments and not of [net].
  static DealsWork _resultsPerDeal(
    NetWeights playouts,
    NetWeights dealing,
    WinChances table,
    int seed,
  ) => (part) {
    final (:seen, :legal, :moves, :from, :count) = part;
    final view = seen.view;
    // Each deal has its own random numbers, so any core can play it.
    final dealer = ViewDealer(
      seen,
      dealing,
      seed: dealSeed(seed, view),
    );
    final results = [for (final _ in moves) <int>[]];
    final choose = netMoves(playouts);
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
        results[i].add(winStepsAfter(points, view, table));
      }
    }
    return results;
  };
}

extension on Iterable<int> {
  int get sum => fold(0, (a, b) => a + b);
}
