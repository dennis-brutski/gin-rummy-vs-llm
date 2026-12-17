// The own_positions command of bin/own_positions.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

import 'options.dart';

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
  // parseOptions keeps only the last value of a repeated option, so a second
  // --in would silently drop the first file.
  if (args.where((a) => a == '--in').length > 1) {
    err
      ..writeln('--in given more than once')
      ..writeln(_usage);
    return 64;
  }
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

  final kept = <String>[];
  final seen = <String>{};
  var read = 0;
  var duplicates = 0;
  var single = 0;
  for (final input in inputs) {
    final lines = await File(input).readAsLines();
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim().isEmpty) continue;
      final String? line;
      try {
        final record = jsonDecode(lines[i]) as Map<String, Object?>;
        if (record['type'] != 'decision') continue;
        read++;
        final (s, legal) = positionOfDecision(record);
        line = legal.length < 2 ? null : positionJson(s, legal);
        // Any bad record, whatever it throws, is reported by its line number.
        // ignore: avoid_catches_without_on_clauses
      } catch (e) {
        err.writeln('$input line ${i + 1}: ${_message(e)}. No file written.');
        return 1;
      }
      if (line == null) {
        single++;
      } else if (seen.add(line)) {
        kept.add(line);
      } else {
        duplicates++;
      }
    }
  }

  final file = File(path).openWrite();
  for (final line in kept) {
    file.writeln(line);
  }
  await file.close();
  err.writeln(
    '$read records read, ${kept.length} positions kept, '
    '$duplicates duplicates dropped, '
    '$single positions with one legal action skipped',
  );
  return 0;
}

String _message(Object e) => switch (e) {
  FormatException(:final message) => message,
  ArgumentError(:final message) => '$message',
  _ => 'not a decision record ($e)',
};
