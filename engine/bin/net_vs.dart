// SPIKE: the small network against a bot, one game per isolate, each result
// printed as its game ends. The network sits in seat 0 on even games.
//
//   dart run bin/net_vs.dart weights.json teacher:640 GAMES SEED
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

Future<void> main(List<String> args) async {
  final [weights, opponent, gamesText, seedText] = args;
  final games = int.parse(gamesText), seed = int.parse(seedText);
  final watch = Stopwatch()..start();
  var netWins = 0, done = 0;
  final points = [0, 0];
  await Future.wait([
    for (var g = 0; g < games; g++)
      Isolate.run(() async {
        final netSeat = g.isEven ? 0 : 1;
        final players = [
          NetPlayer(weights),
          botByName(opponent, (seed + g) * 2),
        ];
        final r = await playGame(
          netSeat == 0 ? players : players.reversed.toList(),
          seed + g,
        );
        return (g, netSeat, r.winner, r.finalScores, r.hands);
      }).then((result) {
        final (g, netSeat, winner, scores, hands) = result;
        final netWon = winner == netSeat;
        if (netWon) netWins++;
        points[0] += scores[netSeat];
        points[1] += scores[1 - netSeat];
        done++;
        final m = (watch.elapsed.inSeconds / 60).toStringAsFixed(1);
        print(
          'game ${g + 1} seed ${seed + g} (net in seat $netSeat): '
          '${netWon ? 'net' : opponent} won ${scores[netSeat]}–${scores[1 - netSeat]} '
          'in $hands hands  [$done/$games, $m min]',
        );
      }),
  ]);
  print(
    'net won $netWins of $games; points per game net ${points[0] ~/ games}, '
    '$opponent ${points[1] ~/ games}',
  );
}
