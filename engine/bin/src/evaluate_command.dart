// The evaluate command of bin/evaluate.dart.
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import 'duration_text.dart';

final _usage =
    'usage: dart run bin/evaluate.dart --players <name,name,...> '
    '[--games N] [--seed S] [--jobs N]\n'
    'players: two or more different ones of $botNamesHelp';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> evaluateCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'players', 'games', 'seed', 'jobs'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final players = (opts['players'] ?? '').split(',');
  final games = int.tryParse(opts['games'] ?? '100');
  final seed = int.tryParse(opts['seed'] ?? '1');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (players.length < 2 ||
      players.toSet().length != players.length ||
      players.any((p) => !isBotName(p)) ||
      games == null ||
      games < 1 ||
      seed == null ||
      jobs == null ||
      jobs < 1) {
    err.writeln(_usage);
    return 64;
  }

  final pairs = pairsOf(players);
  final total = pairs.length * games;
  final progress = ReceivePort();
  final clock = Stopwatch()..start();
  var done = 0;
  final allDone = progress.take(total).forEach((message) {
    done++;
    err.writeln(_progressLine(pairs, message as _Played, done, total, clock));
  });
  final jobResults = await Future.wait([
    for (var job = 0; job < jobs; job++)
      _job(players, games, seed, job, jobs, progress.sendPort),
  ]);
  // The records and the progress messages come through different ports.
  await allDone;
  progress.close();
  final records = [for (final _ in pairs) <SeriesRecord>[]];
  for (final (pair, record) in jobResults.expand((r) => r)) {
    records[pair].add(record);
  }
  _report(out, evaluate(players, records));
  return 0;
}

/// A finished game and the number of its pair in [pairsOf].
typedef _Played = (int pair, SeriesRecord record);

/// [_play] in its own isolate. A function of its own, so that the closure
/// sent to the isolate captures nothing but these arguments.
Future<List<_Played>> _job(
  List<String> players,
  int games,
  int seed,
  int job,
  int jobs,
  SendPort progress,
) => Isolate.run(() => _play(players, games, seed, job, jobs, progress));

/// Every [jobs]-th game of the evaluation, from number [job] on.
Future<List<_Played>> _play(
  List<String> players,
  int games,
  int seed,
  int job,
  int jobs,
  SendPort progress,
) async {
  final pairs = pairsOf(players);
  final schedule = alternatingGames(seed, games);
  final played = <_Played>[];
  for (var i = job; i < pairs.length * games; i += jobs) {
    final pair = i ~/ games;
    final (a, b) = pairs[pair];
    final record = await playSeriesGame(
      schedule[i % games],
      a: (gameSeed) => botByName(a, gameSeed * 2),
      b: (gameSeed) => botByName(b, gameSeed * 2 + 1),
    );
    played.add((pair, record));
    progress.send((pair, record));
  }
  return played;
}

/// One line on a game that has just ended, as the [done]th of [total]. It
/// names the players as the command line does: a Teacher's own name does not
/// tell its settings.
String _progressLine(
  List<(String, String)> pairs,
  _Played played,
  int done,
  int total,
  Stopwatch clock,
) {
  final (pair, SeriesRecord(:game, :record)) = played;
  final (a, b) = pairs[pair];
  final [p0, p1] = [
    for (var seat = 0; seat < 2; seat++) game.sideAt(seat) == Side.a ? a : b,
  ];
  final [s0, s1] = record.finalScores;
  final result = switch (record.winner) {
    0 => '$p0 beat $p1 $s0–$s1',
    1 => '$p1 beat $p0 $s1–$s0',
    _ => '$p0 and $p1 ended without a winner $s0–$s1',
  };
  final elapsed = clock.elapsed;
  final left = elapsed * ((total - done) / done);
  return 'game $done of $total done · $result · '
      '${durationText(elapsed)} so far · about ${estimateText(left)} left';
}

void _report(StringSink out, Evaluation result) {
  final width = result.opponentsBeaten.keys
      .map((name) => name.length)
      .reduce((a, b) => a > b ? a : b);
  for (final (:a, :b) in result.pairs) {
    out.writeln('${a.player} – ${b.player}, ${a.games} games');
    for (final side in [a, b]) {
      final (:lo, :hi) = side.interval;
      out.writeln(
        '  ${side.player.padRight(width)}  '
        'wins ${_pct(side.winRate)}% [${_pct(lo)}–${_pct(hi)}]  '
        'avg points ${side.averagePoints.round()}  '
        'gin ${_pct(side.ginShare)}%  '
        'undercut ${_pct(side.undercutShare)}%',
      );
    }
  }
  out.writeln('opponents beaten');
  for (final MapEntry(key: name, value: beaten)
      in result.opponentsBeaten.entries) {
    out.writeln(
      '  ${name.padRight(width)}  '
      '$beaten of ${result.opponentsBeaten.length - 1}',
    );
  }
}

String _pct(double x) => (x * 100).toStringAsFixed(1);
