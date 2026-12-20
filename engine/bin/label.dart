// Adds the Teacher's labels to every position of a file of position lines,
// such as those positions.dart writes or those a model reached in its games.
// Lines keep their order and their seeds; the same input gives the same file
// for any number of --jobs. A line that does not read back to a position, or
// whose legal actions are not those of its position, stops the run with exit
// code 1 and no file. --teacher is a number of deals (N is teacher:N) or a
// Teacher by name, with options, as botByName reads it, such as
// teacher:640:2+end80+saved8.
//
//   dart run bin/label.dart --in positions.jsonl --teacher 160
//       --out labelled.jsonl [--jobs N]
import 'dart:io';

import 'src/label_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await labelCommand(args, stdout, stderr);
}
