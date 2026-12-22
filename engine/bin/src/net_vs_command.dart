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
  final played = <SeriesRecord>[];
  await Future.wait([
    for (final (g, game) in alternatingGames(seed, games).indexed)
      _game(weights, opponent, game).then((result) {
        played.add(result);
        final m = (watch.elapsed.inSeconds / 60).toStringAsFixed(1);
        out.writeln(
          'game ${g + 1} seed ${game.seed} (net in seat ${game.seatOfA}): '
          '${result.winner == Side.a ? 'net' : opponent} won '
          '${result.pointsOf(Side.a)}–${result.pointsOf(Side.b)} '
          'in ${result.record.hands} hands  '
          '[${played.length}/$games, $m min]',
        );
      }),
  ]);
  final net = SideResult('net', Side.a, played);
  final bot = SideResult(opponent, Side.b, played);
  out.writeln(
    'net won ${net.wins} of $games; '
    'points per game net ${net.points ~/ games}, '
    '$opponent ${bot.points ~/ games}',
  );
}

/// Plays [game] in its own isolate, with the network as side A. A function of
/// its own, so that the closure sent to the isolate captures nothing but these
/// arguments.
Future<SeriesRecord> _game(String weights, String opponent, SeriesGame game) =>
    Isolate.run(
      () => playSeriesGame(
        game,
        a: (_) => NetPlayer(weights),
        b: (gameSeed) => botByName(opponent, gameSeed * 2),
      ),
    );
