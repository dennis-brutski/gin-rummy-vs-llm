// Measures bots on labelled positions: for each player, the Teacher's highest
// value minus the value of the move it plays, in points, averaged over the
// positions and by kind of decision (draw, discard, knock or gin). The file
// needs the Teacher's values (positions.dart with --teacher). The output is the
// same for any number of --jobs.
//
//   dart run bin/value_lost.dart --positions positions.jsonl
//       --players greedy,careful [--jobs N]
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'src/options.dart';

final _usage =
    'usage: dart run bin/value_lost.dart --positions file.jsonl '
    '--players <name,name,...> [--jobs N]\n'
    'players: any of $botNamesHelp';

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'positions', 'players', 'jobs'});
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final path = opts['positions'];
  final players = opts['players']?.split(',');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (path == null ||
      players == null ||
      players.any((p) => !isBotName(p)) ||
      jobs == null ||
      jobs < 1) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  final List<Map<String, Object?>> lines;
  try {
    final file = File(path);
    if (!file.existsSync()) throw FormatException('no file $path');
    lines = labelledPositionsFrom(path, file.readAsLinesSync());
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 64;
    return;
  }

  final parts = await Future.wait([
    for (var job = 0; job < jobs; job++)
      Isolate.run(() => _measure(players, lines, job, jobs)),
  ]);
  for (final (p, name) in players.indexed) {
    final lost = [
      for (var i = 0; i < lines.length; i++) parts[i % jobs][i ~/ jobs][p],
    ];
    stdout.writeln(valueLostLine(name, lost));
  }
}

/// For every [jobs]-th line from number [job] on, each player's kind of
/// decision and value lost, in the order of [players].
Future<List<List<(DecisionKind, double)>>> _measure(
  List<String> players,
  List<Map<String, Object?>> lines,
  int job,
  int jobs,
) async {
  final result = <List<(DecisionKind, double)>>[];
  for (var i = job; i < lines.length; i += jobs) {
    final line = lines[i];
    final s = stateFromPositionLine(line);
    final legal = legalOf(line);
    final kind = decisionKindOf(s.phase, legal);
    final values = valuesOf(line);
    result.add([
      for (final name in players)
        (
          kind,
          valueLost(
            values,
            (await botByName(
              name,
              line['seed']! as int,
            ).decide(viewFor(s, s.turn), legal)).action.id,
          ),
        ),
    ]);
  }
  return result;
}
