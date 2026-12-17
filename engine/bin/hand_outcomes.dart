// Plays the first hand of many games, Careful against Careful, and writes how
// often each result came up as a Dart source file: points from the dealer's
// side, negative if the other seat won, 0 for a drawn hand. The Teacher's win
// chances are worked out from the checked-in file, made with
//
//   dart run bin/hand_outcomes.dart --hands 200000 --seed 1000000
//       > lib/src/careful_hand_outcomes.dart
import 'dart:io';

import 'src/hand_outcomes_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await handOutcomesCommand(args, stdout, stderr);
}
