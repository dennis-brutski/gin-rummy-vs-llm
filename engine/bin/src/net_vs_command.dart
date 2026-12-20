// The net_vs command of bin/net_vs.dart.
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

final _usage =
    'usage: dart run bin/net_vs.dart weights.json OPPONENT GAMES SEED\n'
    'OPPONENT: one of $botNamesHelp; GAMES at least 1';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> netVsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  if (args case [
    final weights,
    final opponent,
    final gamesText,
    final seedText,
  ]) {
    final games = int.tryParse(gamesText);
    final seed = int.tryParse(seedText);
    if (games == null || games < 1 || seed == null) {
      err.writeln(_usage);
      return 64;
    }
    for (final name in ['net:$weights', opponent]) {
      try {
        botByName(name, 0);
      } on ArgumentError catch (e) {
        err
          ..writeln('"$name": ${e.message}')
          ..writeln(_usage);
        return 64;
      }
    }
    await _play(weights, opponent, games, seed, out);
    return 0;
  }
  err.writeln(_usage);
  return 64;
}

/// Plays the [games], one per isolate, and writes each result as its game
/// ends, then the summary. The network sits in seat 0 on even games.
Future<void> _play(
  String weights,
  String opponent,
  int games,
  int seed,
  StringSink out,
) async {
  final watch = Stopwatch()..start();
  var netWins = 0, done = 0;
  final points = [0, 0];
  await Future.wait([
    for (var g = 0; g < games; g++)
      Isolate.run(() => _game(weights, opponent, seed, g)).then((result) {
        final (netSeat, winner, scores, hands) = result;
        final netWon = winner == netSeat;
        if (netWon) netWins++;
        points[0] += scores[netSeat];
        points[1] += scores[1 - netSeat];
        done++;
        final m = (watch.elapsed.inSeconds / 60).toStringAsFixed(1);
        out.writeln(
          'game ${g + 1} seed ${seed + g} (net in seat $netSeat): '
          '${netWon ? 'net' : opponent} won ${scores[netSeat]}–${scores[1 - netSeat]} '
          'in $hands hands  [$done/$games, $m min]',
        );
      }),
  ]);
  out.writeln(
    'net won $netWins of $games; points per game net ${points[0] ~/ games}, '
    '$opponent ${points[1] ~/ games}',
  );
}

/// Game [g]: the network's seat, the winner, the final scores and the hands.
Future<(int, int?, List<int>, int)> _game(
  String weights,
  String opponent,
  int seed,
  int g,
) async {
  final netSeat = g.isEven ? 0 : 1;
  final players = [NetPlayer(weights), botByName(opponent, (seed + g) * 2)];
  final r = await playGame(
    netSeat == 0 ? players : players.reversed.toList(),
    seed + g,
  );
  return (netSeat, r.winner, r.finalScores, r.hands);
}
