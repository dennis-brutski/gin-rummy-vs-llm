import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'fast_net.dart';
import 'playouts.dart';

/// What [SearchPlayer.search] found: the move it plays, and the chance to win
/// the game (0 to 1) by output of the network after each move it played out.
typedef Searched = ({Action move, Map<int, double> chances});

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
    final moves = legal.length == 1 ? legal : _compared(seen, legal);
    if (moves.length == 1) return (move: moves.single, chances: const {});

    final view = seen.view;
    final random = Random(
      seed * 100003 + view.handNo * 1009 + view.history.length,
    );
    guessing.start();
    final (hands, stocks) = guesser.deal(
      seen,
      count: deals,
      seed: random.nextInt(1 << 32),
    );
    guessing.stop();
    final outputs = [for (final move in moves) netActionIndex(move)];
    final out = playOut(playoutState(seen, legal), hands, stocks, outputs);

    // Seat 1 deals hand 1, and the deal alternates.
    final nextDealer = view.handNo.isOdd ? 0 : 1;
    int stepsAfter(int points) => winChances.steps(
      mine: view.scores[view.seat] + max(points, 0),
      theirs: view.scores[1 - view.seat] + max(-points, 0),
      dealing: view.seat == nextDealer,
    );
    final results = [
      for (var i = 0; i < moves.length; i++)
        [
          for (var n = 0; n < deals; n++)
            stepsAfter(out[2 * (n * moves.length + i)]),
        ],
    ];
    var best = 0;
    var bestLead = 0.0;
    for (var i = 1; i < moves.length; i++) {
      final (lead, error) = _lead(results[i], results[0]);
      if (lead > error && lead > bestLead) (best, bestLead) = (i, lead);
    }
    return (
      move: moves[best],
      chances: {
        for (final (i, output) in outputs.indexed)
          output:
              results[i].reduce((a, b) => a + b) / deals / WinChances.certain,
      },
    );
  }

  /// The moves to play out, the network's favourite first.
  List<Action> _compared(SeatKnowledge seen, List<Action> legal) {
    // A copy: the outputs change with the next call.
    final y = List.of(net.forward(netFeatures(seen.view, legal)));
    double score(Action move) => y[netActionIndex(move)];
    final order = [...legal]..sort((a, b) => score(b).compareTo(score(a)));
    double odds(Action move) => exp(score(move) - score(order.first));
    final total = legal.fold(0.0, (sum, move) => sum + odds(move));
    final moves = [
      for (final move in order.take(_most))
        if (odds(move) / total >= _leastChance) move,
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
  /// the same deals, and the standard error of that.
  static (double, double) _lead(List<int> results, List<int> base) {
    final n = results.length;
    final ahead = [for (var i = 0; i < n; i++) results[i] - base[i]];
    final mean = ahead.reduce((a, b) => a + b) / n;
    final squares = ahead.fold(0.0, (sum, x) => sum + pow(x - mean, 2));
    return (mean, sqrt(squares / (n - 1) / n));
  }
}
