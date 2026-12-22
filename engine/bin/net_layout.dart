// Writes the layout of the small network's inputs and outputs for
// train/net/layout.py. Run it after a change of the layout, which also needs
// new weights:
//
//   dart run bin/net_layout.dart ../train/net/layout.json
import 'dart:io';

import 'src/net_layout_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await netLayoutCommand(args, stdout, stderr);
}
