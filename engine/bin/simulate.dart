// Plays bots against each other and prints win rates with 95% Wilson
// intervals.
//
//   dart run bin/simulate.dart --p0 greedy --p1 random --games 1000 --seed 1
//       [--out games.jsonl]
import 'dart:io';

import 'src/simulate_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await simulateCommand(args, stdout, stderr);
}
