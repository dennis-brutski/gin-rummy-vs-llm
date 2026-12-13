// Plays bots against each other and prints win rates with 95% Wilson
// intervals.
//
//   dart run bin/simulate.dart --p0 greedy --p1 random --games 1000 --seed 1
//       [--out games.jsonl]
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/bots/bot_by_name.dart';

import 'src/options.dart';

final _bots = botNames.join('|');
final _usage =
    'usage: dart run bin/simulate.dart --p0 <$_bots> '
    '--p1 <$_bots> [--games N] [--seed S] [--out file.jsonl]';

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'p0', 'p1', 'games', 'seed', 'out'});
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final kinds = [opts['p0'] ?? '', opts['p1'] ?? ''];
  final games = int.tryParse(opts['games'] ?? '100');
  final seed = int.tryParse(opts['seed'] ?? '1');
  if (kinds.any((k) => !botNames.contains(k)) ||
      games == null ||
      games < 1 ||
      seed == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final out = opts['out'] == null ? null : File(opts['out']!).openWrite();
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
    out?.writeln(
      jsonEncode({
        'seed': record.seed,
        'players': record.players,
        'winner': record.winner,
        'finalScores': record.finalScores,
        'hands': record.hands,
      }),
    );
  }
  await out?.close();

  final labels = [
    for (var p = 0; p < 2; p++)
      kinds[0] == kinds[1] ? '${kinds[p]}(p$p)' : kinds[p],
  ];
  final width = labels.map((l) => l.length).reduce((a, b) => a > b ? a : b);
  for (var p = 0; p < 2; p++) {
    final label = labels[p];
    final w = wilson(wins[p], games);
    stdout.writeln(
      '${label.padRight(width)}  wins ${wins[p]}/$games  '
      '${_pct(wins[p] / games)}% [${_pct(w.lo)}–${_pct(w.hi)}]  '
      'avg points ${(points[p] / games).round()}',
    );
  }
}

String _pct(double x) => (x * 100).toStringAsFixed(1);
