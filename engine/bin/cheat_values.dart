// Values every legal move of a label file again with the opponent's real hand
// known (the stock still shuffled), to measure what seeing it is worth. The
// output is the label file with `cheat`, `cheat_values` and
// `cheat_std_errors` added. Run shards with --step and --offset.
//
//   dart run bin/cheat_values.dart --in labels.jsonl --deals 160
//       [--step 24 --offset 0] > out.jsonl
import 'dart:io';

import 'src/cheat_values_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await cheatValuesCommand(args, stdout, stderr);
}
