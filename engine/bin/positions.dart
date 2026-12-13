// Writes a fixed set of positions, one JSON object per line: one decision from
// each of --count Greedy against Careful games. The same arguments always give
// the same file, for any number of --jobs. With --teacher each line also has
// the Teacher's action and its value for every legal one, from that many deals.
//
//   dart run bin/positions.dart --count 2000 --seed 9000000
//       --out positions.jsonl [--teacher 160] [--jobs N]
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/src/positions.dart';

import 'src/options.dart';

const _usage =
    'usage: dart run bin/positions.dart --out file.jsonl [--count N] '
    '[--seed S] [--teacher <deals, at least 2>] [--jobs N]\n'
    'Game seeds 9000000 to 9999999 are kept for evaluation and must not be '
    'used for training data.';

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'count', 'seed', 'out', 'teacher', 'jobs'});
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final count = int.tryParse(opts['count'] ?? '2000');
  final seed = int.tryParse(opts['seed'] ?? '9000000');
  final path = opts['out'];
  final deals = int.tryParse(opts['teacher'] ?? '');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (count == null ||
      count < 1 ||
      seed == null ||
      path == null ||
      (opts.containsKey('teacher') && (deals == null || deals < 2)) ||
      jobs == null ||
      jobs < 1) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final lines = await Future.wait([
    for (var job = 0; job < jobs; job++)
      Isolate.run(() => _lines(count, seed, deals, job, jobs)),
  ]);
  final out = File(path).openWrite();
  for (var i = 0; i < count; i++) {
    out.writeln(lines[i % jobs][i ~/ jobs]);
  }
  await out.close();
}

/// Every [jobs]-th line of the file, from number [job] on.
Future<List<String>> _lines(
  int count,
  int seed,
  int? deals,
  int job,
  int jobs,
) async => [
  for (var i = job; i < count; i += jobs)
    await positionLine(seed + i, teacherDeals: deals),
];
