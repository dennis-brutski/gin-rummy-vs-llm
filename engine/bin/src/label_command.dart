// The label command of bin/label.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import 'spread.dart';
import 'teacher_option.dart';

final _usage =
    'usage: dart run bin/label.dart --in positions.jsonl '
    '--teacher $teacherOptionHelp --out labelled.jsonl [--jobs N]';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> labelCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'in', 'teacher', 'out', 'jobs'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final input = opts['in'];
  final path = opts['out'];
  final teacher = teacherOption(opts['teacher'] ?? '');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (input == null ||
      path == null ||
      teacher == null ||
      jobs == null ||
      jobs < 1) {
    err.writeln(_usage);
    return 64;
  }

  final positions = <(GameState, List<Action>)>[];
  final lines = await File(input).readAsLines();
  for (var i = 0; i < lines.length; i++) {
    final position = _read(lines[i]);
    if (position == null) {
      err.writeln(
        '$input line ${i + 1}: not a position line with its legal actions. '
        'No file written.',
      );
      return 1;
    }
    positions.add(position);
  }

  final labelled = await _label(positions, teacher, jobs);
  final file = File(path).openWrite();
  for (final line in labelled) {
    file.writeln(line);
  }
  await file.close();
  err.writeln(
    '${positions.length} positions, '
    '${positions.where((p) => offersKnockOrGin(p.$2)).length} '
    'offer a knock or gin',
  );
  return 0;
}

/// The position of [line] and its legal actions, or null if [line] does not
/// read back to a position or its `legal` differs from `legalActions`.
(GameState, List<Action>)? _read(String line) {
  try {
    final decoded = jsonDecode(line) as Map<String, Object?>;
    final s = stateFromPositionLine(decoded);
    final legal = legalActions(s);
    final ids = [for (final id in decoded['legal']! as List) id as String];
    if (ids.length != legal.length) return null;
    for (var i = 0; i < ids.length; i++) {
      if (ids[i] != legal[i].id) return null;
    }
    return (s, legal);
    // Any malformed line, whatever it throws, is reported by its number.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return null;
  }
}

Future<List<String>> _label(
  List<(GameState, List<Action>)> positions,
  TeacherPlayer Function(int seed) teacher,
  int jobs,
) => spread(
  jobs,
  positions.length,
  (i) async => positionJson(positions[i].$1, positions[i].$2, teacher: teacher),
);
