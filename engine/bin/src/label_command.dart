// The label command of bin/label.dart.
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

  final List<(GameState, List<Action>)> positions;
  try {
    positions = await readPositionLines(
      input,
      File(input).openRead(),
    ).map((p) => (p.state, p.legal)).toList();
  } on FormatException catch (e) {
    err.writeln('${e.message}. No file written.');
    return 1;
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

Future<List<String>> _label(
  List<(GameState, List<Action>)> positions,
  TeacherPlayer Function(int seed) teacher,
  int jobs,
) => spread(
  jobs,
  positions.length,
  (i) async => positionJson(positions[i].$1, positions[i].$2, teacher: teacher),
);
