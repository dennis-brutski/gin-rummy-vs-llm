// Turns labelled positions into the small network's inputs for
// train/net/train_net.py. One JSON line per position: `i` and `f`, the
// indices and values of the inputs that are not 0; `a`, the output of each
// legal move; `v` and `se`, the Teacher's values and standard errors in the
// same order.
//
//   dart run bin/net_data.dart labelled.jsonl net-data.jsonl
import 'dart:io';

import 'src/net_data_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await netDataCommand(args, stdout, stderr);
}
