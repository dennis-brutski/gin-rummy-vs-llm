// The evaluate command of bin/evaluate.dart.
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'options.dart';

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

  final records = await Future.wait([
    for (var job = 0; job < jobs; job++)
      Isolate.run(() => _play(players, games, seed, job, jobs)),
  ]);
  _report(out, evaluate(players, [for (final r in records) ...r]));
  return 0;
}

/// Every [jobs]-th game of the evaluation, from number [job] on.
Future<List<GameRecord>> _play(
  List<String> players,
  int games,
  int seed,
  int job,
  int jobs,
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
    );
    records.add(_named(record, g.isOdd ? [b, a] : [a, b]));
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
