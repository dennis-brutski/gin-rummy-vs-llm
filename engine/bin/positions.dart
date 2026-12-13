// Writes a fixed set of positions, one JSON object per line: one decision from
// each of --count Greedy against Careful games. The same arguments always give
// the same file.
//
//   dart run bin/positions.dart --count 2000 --seed 9000000
//       --out positions.jsonl
import 'dart:io';

import 'package:gin_engine/src/positions.dart';

import 'src/options.dart';

const _usage =
    'usage: dart run bin/positions.dart --out file.jsonl [--count N] '
    '[--seed S]\n'
    'Game seeds 9000000 to 9999999 are kept for evaluation and must not be '
    'used for training data.';

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'count', 'seed', 'out'});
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
  if (count == null || count < 1 || seed == null || path == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final out = File(path).openWrite();
  for (var i = 0; i < count; i++) {
    out.writeln(await positionLine(seed + i));
  }
  await out.close();
}
