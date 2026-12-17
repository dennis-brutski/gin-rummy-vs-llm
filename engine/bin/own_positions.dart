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
import 'dart:io';

import 'src/own_positions_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await ownPositionsCommand(args, stdout, stderr);
}
