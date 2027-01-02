import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/deal_results.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'fast_net.dart';
import 'playouts.dart';

/// What [SearchPlayer.search] found: the move it plays, and the chance to win
/// the game (0 to 1) by output of the network after each move it played out.
typedef Searched = ({Action move, Map<int, double> chances});

/// How a hand ends after a move, over all its playouts: the share the player
/// wins in percent, and the points on average when it wins and when it loses.
/// All rounded, 0 for what never happens.
typedef Forecast = ({int won, int gain, int loss});

/// The forecast of playouts that gave the player [points].
Forecast forecastOf(List<int> points) {
  final gains = [for (final p in points) if (p > 0) p];
  final losses = [for (final p in points) if (p < 0) -p];
  int average(List<int> of) =>
      of.isEmpty ? 0 : (of.reduce((a, b) => a + b) / of.length).round();
  return (
    won: (100 * gains.length / points.length).round(),
    gain: average(gains),
    loss: average(losses),
  );
}

/// Plays the best moves of [net] out on [deals] hands that [guesser] deals and
/// takes the best by chance to win the game, if it is more than one standard
/// error ahead of the network's favourite. The bot that `search_games.dart`
/// records; the app's is `NetSearchPlayer`.
final class SearchPlayer {
  SearchPlayer({
    required this.net,
    required this.guesser,
    required this.playOut,
    required this.winChances,
    required this.seed,
  });

  static const deals = 60;

  /// How many of the network's best moves are compared, and the least chance
  /// it must give them.
  static const _most = 4;
  static const _leastChance = 0.01;

  final FastNet net;
  final FastNet guesser;

  /// Plays with [net] too.
  final PlayOut playOut;
  final WinChances winChances;
  final int seed;

  /// How long the guesses took.
  final guessing = Stopwatch();

  /// The move for [seen], one of [legal], which has no big gin.
  Searched search(SeatKnowledge seen, List<Action> legal) {
    final gin = legal.whereType<Gin>().firstOrNull;
    if (gin != null) return (move: gin, chances: const {});
    final moves = legal.length == 1 ? legal : candidates(seen, legal);
    if (moves.length == 1) return (move: moves.single, chances: const {});

    final results = [
      for (final points in _pointsAfter(
        seen,
        legal,
        moves,
        deals: deals,
        seed: dealSeed(seen.view),
      ))
        _steps(points, seen.view),
    ];
    var best = 0;
    var bestLead = 0.0;
    for (var i = 1; i < moves.length; i++) {
      final lead = _lead(results[i], results[0]);
      if (lead > errorOfDifference(results[i], results[0]) && lead > bestLead) {
        (best, bestLead) = (i, lead);
      }
    }
    return (
      move: moves[best],
      chances: {
        for (final (i, move) in moves.indexed)
          netActionIndex(move): _chance(results[i]),
      },
    );
  }

  /// The seed of the deals at the decision of [view], below 2^32.
  int dealSeed(PlayerView view) =>
      Random(seed * 100003 + view.handNo * 1009 + view.history.length)
          .nextInt(1 << 32);

  /// The chance to win and the forecast after each of [moves], all on the same
  /// [deals]. [legal] are all legal moves of [seen], without big gin.
  ({List<double> chances, List<Forecast> forecasts}) playedOut(
    SeatKnowledge seen,
    List<Action> legal,
    List<Action> moves, {
    required int deals,
    required int seed,
  }) {
    final points = _pointsAfter(seen, legal, moves, deals: deals, seed: seed);
    return (
      chances: [for (final of in points) _chance(_steps(of, seen.view))],
      forecasts: [for (final of in points) forecastOf(of)],
    );
  }

  /// The chance to win after each of [points], in the steps of [WinChances].
  List<int> _steps(List<int> points, PlayerView view) => [
    for (final p in points) winStepsAfter(p, view, winChances),
  ];

  /// Per move of [moves] the points the player gets on each of the same
  /// [deals].
  List<List<int>> _pointsAfter(
    SeatKnowledge seen,
    List<Action> legal,
    List<Action> moves, {
    required int deals,
    required int seed,
  }) {
    guessing.start();
    final (hands, stocks) = guesser.deal(seen, count: deals, seed: seed);
    guessing.stop();
    final out = playOut(playoutState(seen, legal), hands, stocks, [
      for (final move in moves) netActionIndex(move),
    ]);
    return [
      for (var i = 0; i < moves.length; i++)
        [
          for (var n = 0; n < deals; n++) out[2 * (n * moves.length + i)],
        ],
    ];
  }

  static double _chance(List<int> steps) =>
      steps.reduce((a, b) => a + b) / steps.length / WinChances.certain;

  /// The moves to play out, the network's favourite first: at least [least]
  /// of them, however sure the network is.
  List<Action> candidates(
    SeatKnowledge seen,
    List<Action> legal, {
    int least = 1,
  }) {
    // A copy: the outputs change with the next call.
    final y = List.of(net.forward(netFeatures(seen.view, legal)));
    double score(Action move) => y[netActionIndex(move)];
    final order = [...legal]..sort((a, b) => score(b).compareTo(score(a)));
    double odds(Action move) => exp(score(move) - score(order.first));
    final total = legal.fold(0.0, (sum, move) => sum + odds(move));
    final moves = [
      for (final (i, move) in order.take(_most).indexed)
        if (i < least || odds(move) / total >= _leastChance) move,
    ];
    // Whether to knock is always a question, however sure the network is.
    if (order.whereType<Knock>().firstOrNull case final knock?) {
      for (final move in [knock, order.whereType<Discard>().first]) {
        if (!moves.contains(move)) moves.add(move);
      }
    }
    return moves;
  }

  /// How far [results] are ahead of [base] on average, two moves' results on
  /// the same deals.
  static double _lead(List<int> results, List<int> base) {
    var sum = 0;
    for (var i = 0; i < results.length; i++) {
      sum += results[i] - base[i];
    }
    return sum / results.length;
  }
}
