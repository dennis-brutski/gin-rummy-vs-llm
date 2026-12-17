// Measures bots on labelled positions: for each player, the Teacher's highest
// value minus the value of the move it plays, in points, averaged over the
// positions and by kind of decision (draw, discard, knock or gin). The file
// needs the Teacher's values (positions.dart with --teacher). The output is the
// same for any number of --jobs.
//
//   dart run bin/value_lost.dart --positions positions.jsonl
//       --players greedy,careful [--jobs N]
import 'dart:io';

import 'src/value_lost_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await valueLostCommand(args, stdout, stderr);
}
