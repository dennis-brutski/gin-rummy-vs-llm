// The evaluate command of bin/evaluate.dart.
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'options.dart';

final _usage =
    'usage: dart run bin/evaluate.dart --players <name,name,...> '
    '[--games N] [--seed S] [--jobs N] [--scores A-B]\n'
    'scores (SPIKE): start every game with the first player at A, the second at B\n'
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
    opts = parseOptions(args, {'players', 'games', 'seed', 'jobs', 'scores'});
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
  final scores = (opts['scores'] ?? '0-0')
      .split('-')
      .map(int.tryParse)
      .toList();
  if (scores.length != 2 || scores.any((s) => s == null || s < 0 || s >= 100)) {
    err.writeln(_usage);
    return 64;
  }
  final start = [scores[0]!, scores[1]!];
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

  final total = pairsOf(players).length * games;
  final progress = ReceivePort();
  final clock = Stopwatch()..start();
  var done = 0;
  final allDone = progress.take(total).forEach((message) {
    done++;
    err.writeln(_progressLine(message as GameRecord, done, total, clock));
  });
  final records = await Future.wait([
    for (var job = 0; job < jobs; job++)
      _job(players, games, seed, job, jobs, start, progress.sendPort),
  ]);
  // The records and the progress messages come through different ports.
  await allDone;
  progress.close();
  _report(out, evaluate(players, [for (final r in records) ...r]));
  return 0;
}

/// [_play] in its own isolate. A function of its own, so that the closure
/// sent to the isolate captures nothing but these arguments.
Future<List<GameRecord>> _job(
  List<String> players,
  int games,
  int seed,
  int job,
  int jobs,
  List<int> start,
  SendPort progress,
) => Isolate.run(() => _play(players, games, seed, job, jobs, start, progress));

/// Every [jobs]-th game of the evaluation, from number [job] on.
Future<List<GameRecord>> _play(
  List<String> players,
  int games,
  int seed,
  int job,
  int jobs,
  List<int> start,
  SendPort progress,
) async {
  final pairs = pairsOf(players);
  final records = <GameRecord>[];
  for (var i = job; i < pairs.length * games; i += jobs) {
    final (a, b) = pairs[i ~/ games];
    final g = i % games;
    final gameSeed = seed + g;
    final pair = [botByName(a, gameSeed * 2), botByName(b, gameSeed * 2 + 1)];
    // Seats alternate: on odd games b sits in seat 0.
    final record = await playGame(
      g.isOdd ? pair.reversed.toList() : pair,
      gameSeed,
      startScores: g.isOdd ? start.reversed.toList() : start,
    );
    final named = _named(record, g.isOdd ? [b, a] : [a, b]);
    records.add(named);
    progress.send(named);
  }
  return records;
}

/// [record] with the names given on the command line: a Teacher's own name
/// does not tell its settings.
GameRecord _named(GameRecord record, List<String> players) => GameRecord(
  seed: record.seed,
  players: players,
  winner: record.winner,
  finalScores: record.finalScores,
  hands: record.hands,
  handResults: record.handResults,
);

/// One line on a game that has just ended, as the [done]th of [total].
String _progressLine(GameRecord game, int done, int total, Stopwatch clock) {
  final [p0, p1] = game.players;
  final [s0, s1] = game.finalScores;
  final result = switch (game.winner) {
    0 => '$p0 beat $p1 $s0–$s1',
    1 => '$p1 beat $p0 $s1–$s0',
    _ => '$p0 and $p1 ended without a winner $s0–$s1',
  };
  final elapsed = clock.elapsed;
  final left = elapsed * ((total - done) / done);
  return 'game $done of $total done · $result · '
      '${_duration(elapsed)} so far · about ${_estimate(left)} left';
}

/// 3 min 10 s, 1 h 2 min 5 s, 7 s.
String _duration(Duration d) {
  final h = d.inHours;
  final min = d.inMinutes % 60;
  final s = d.inSeconds % 60;
  return [
    if (h > 0) '$h h',
    if (h > 0 || min > 0) '$min min',
    '$s s',
  ].join(' ');
}

/// To the second under a minute, else to the minute: 56 min, 1 h 5 min.
String _estimate(Duration d) {
  if (d.inSeconds < 60) return '${d.inSeconds} s';
  final minutes = (d.inSeconds / 60).round();
  final h = minutes ~/ 60;
  return [if (h > 0) '$h h', '${minutes % 60} min'].join(' ');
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
