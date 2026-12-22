// The own_positions command of bin/own_positions.dart.
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

const _usage =
    'usage: dart run bin/own_positions.dart '
    '--in decisions.jsonl[,more.jsonl,...] --out positions.jsonl\n'
    '--in takes one decision log or a comma-separated list of them.';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> ownPositionsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'in', 'out'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final inputs = opts['in']?.split(',').where((p) => p.isNotEmpty).toList();
  final path = opts['out'];
  if (inputs == null || inputs.isEmpty || path == null) {
    err.writeln(_usage);
    return 64;
  }

  final positions = DecisionPositions();
  try {
    for (final input in inputs) {
      positions.addLines(input, await File(input).readAsLines());
    }
  } on FormatException catch (e) {
    err.writeln('${e.message}. No file written.');
    return 1;
  }

  final kept = positions.positions;
  final file = File(path).openWrite();
  for (final position in kept) {
    file.writeln(position.line);
  }
  await file.close();
  err.writeln(
    '${positions.read} records read, ${kept.length} positions kept, '
    '${positions.duplicates} duplicates dropped, '
    '${positions.single} positions with one legal action skipped',
  );
  return 0;
}
