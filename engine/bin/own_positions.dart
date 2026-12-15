// Turns the decisions of match.dart decision logs into position lines for
// label.dart: the positions a model reached in its own games. Reads the
// `type: decision` records of every --in file in order and skips all other
// records. Keeps positions with at least two legal actions, drops a position
// whose line equals an earlier one, and keeps the input order, so the same
// input gives the same file. A record with a game seed kept for evaluation
// (9000000 or more), a missing field, or a `legal` that differs from the legal
// actions of its position stops the run with exit code 1 and no file.
//
//   dart run bin/own_positions.dart --in own-careful.jsonl,own-patient.jsonl
//       --out own.jsonl
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

import 'src/options.dart';

const _usage =
    'usage: dart run bin/own_positions.dart '
    '--in decisions.jsonl[,more.jsonl,...] --out positions.jsonl\n'
    '--in takes one decision log or a comma-separated list of them.';

Future<void> main(List<String> args) async {
  // parseOptions keeps only the last value of a repeated option, so a second
  // --in would silently drop the first file.
  if (args.where((a) => a == '--in').length > 1) {
    stderr
      ..writeln('--in given more than once')
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'in', 'out'});
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final inputs = opts['in']?.split(',').where((p) => p.isNotEmpty).toList();
  final path = opts['out'];
  if (inputs == null || inputs.isEmpty || path == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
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
        stderr.writeln(
          '$input line ${i + 1}: ${_message(e)}. No file written.',
        );
        exitCode = 1;
        return;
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

  final out = File(path).openWrite();
  for (final line in kept) {
    out.writeln(line);
  }
  await out.close();
  stderr.writeln(
    '$read records read, ${kept.length} positions kept, '
    '$duplicates duplicates dropped, '
    '$single positions with one legal action skipped',
  );
}

String _message(Object e) => switch (e) {
  FormatException(:final message) => message,
  ArgumentError(:final message) => '$message',
  _ => 'not a decision record ($e)',
};
