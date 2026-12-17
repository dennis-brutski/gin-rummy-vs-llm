// The simulate command of bin/simulate.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

import 'options.dart';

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
  final wins = [0, 0];
  final points = [0, 0];
  for (var g = 0; g < games; g++) {
    final gameSeed = seed + g;
    // Seats alternate: on odd games p1 sits in seat 0.
    final swap = g.isOdd;
    final bySeat = swap ? [1, 0] : [0, 1];
    final players = [
      for (final p in bySeat) botByName(kinds[p], gameSeed * 2 + p),
    ];
    final record = await playGame(players, gameSeed);
    for (var seat = 0; seat < 2; seat++) {
      points[bySeat[seat]] += record.finalScores[seat];
    }
    if (record.winner != null) wins[bySeat[record.winner!]]++;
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
  for (var p = 0; p < 2; p++) {
    final label = labels[p];
    final w = wilson(wins[p], games);
    out.writeln(
      '${label.padRight(width)}  wins ${wins[p]}/$games  '
      '${_pct(wins[p] / games)}% [${_pct(w.lo)}–${_pct(w.hi)}]  '
      'avg points ${(points[p] / games).round()}',
    );
  }
  return 0;
}

String _pct(double x) => (x * 100).toStringAsFixed(1);
