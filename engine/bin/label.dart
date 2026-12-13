// Adds the Teacher's labels to every position of a file of position lines,
// such as those positions.dart writes or those a model reached in its games.
// Lines keep their order and their seeds; the same input gives the same file
// for any number of --jobs. A line that does not read back to a position, or
// whose legal actions are not those of its position, stops the run with exit
// code 1 and no file.
//
//   dart run bin/label.dart --in positions.jsonl --teacher 160
//       --out labelled.jsonl [--jobs N]
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

import 'src/options.dart';
import 'src/spread.dart';

const _usage =
    'usage: dart run bin/label.dart --in positions.jsonl '
    '--teacher <deals, at least 2> --out labelled.jsonl [--jobs N]';

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'in', 'teacher', 'out', 'jobs'});
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final input = opts['in'];
  final path = opts['out'];
  final deals = int.tryParse(opts['teacher'] ?? '');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (input == null ||
      path == null ||
      deals == null ||
      deals < 2 ||
      jobs == null ||
      jobs < 1) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final positions = <(GameState, List<Action>)>[];
  final lines = await File(input).readAsLines();
  for (var i = 0; i < lines.length; i++) {
    final position = _read(lines[i]);
    if (position == null) {
      stderr.writeln(
        '$input line ${i + 1}: not a position line with its legal actions. '
        'No file written.',
      );
      exitCode = 1;
      return;
    }
    positions.add(position);
  }

  final labelled = await _label(positions, deals, jobs);
  final out = File(path).openWrite();
  for (final line in labelled) {
    out.writeln(line);
  }
  await out.close();
  stderr.writeln(
    '${positions.length} positions, '
    '${positions.where((p) => offersKnockOrGin(p.$2)).length} '
    'offer a knock or gin',
  );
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
  int deals,
  int jobs,
) => spread(
  jobs,
  positions.length,
  (i) async =>
      positionJson(positions[i].$1, positions[i].$2, teacherDeals: deals),
);
