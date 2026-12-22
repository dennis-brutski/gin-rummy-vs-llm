// The simulate command of bin/simulate.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

final _usage =
    'usage: dart run bin/simulate.dart --p0 <bot> --p1 <bot> '
    '[--games N] [--seed S] [--out file.jsonl]\n'
    'bots: $botNamesHelp';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> simulateCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'p0', 'p1', 'games', 'seed', 'out'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final kinds = [opts['p0'] ?? '', opts['p1'] ?? ''];
  final games = int.tryParse(opts['games'] ?? '100');
  final seed = int.tryParse(opts['seed'] ?? '1');
  if (kinds.any((k) => !isBotName(k)) ||
      games == null ||
      games < 1 ||
      seed == null) {
    err.writeln(_usage);
    return 64;
  }

  final gameLog = opts['out'] == null ? null : File(opts['out']!).openWrite();
  final played = <SeriesRecord>[];
  for (final game in alternatingGames(seed, games)) {
    final result = await playSeriesGame(
      game,
      a: (gameSeed) => botByName(kinds[0], gameSeed * 2),
      b: (gameSeed) => botByName(kinds[1], gameSeed * 2 + 1),
    );
    played.add(result);
    final record = result.record;
    gameLog?.writeln(
      jsonEncode({
        'seed': record.seed,
        'players': record.players,
        'winner': record.winner,
        'finalScores': record.finalScores,
        'hands': record.hands,
      }),
    );
  }
  await gameLog?.close();

  final labels = [
    for (var p = 0; p < 2; p++)
      kinds[0] == kinds[1] ? '${kinds[p]}(p$p)' : kinds[p],
  ];
  final width = labels.map((l) => l.length).reduce((a, b) => a > b ? a : b);
  for (final side in Side.values) {
    final result = SideResult(labels[side.index], side, played);
    final (:lo, :hi) = result.interval;
    out.writeln(
      '${result.player.padRight(width)}  wins ${result.wins}/$games  '
      '${_pct(result.winRate)}% [${_pct(lo)}–${_pct(hi)}]  '
      'avg points ${result.averagePoints.round()}',
    );
  }
  return 0;
}

String _pct(double x) => (x * 100).toStringAsFixed(1);
