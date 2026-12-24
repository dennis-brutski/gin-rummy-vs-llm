// Plays every bot against every other and prints, for both sides of each pair,
// the win rate with its 95% Wilson interval, the average points per game and
// the shares of all hands played that it won by gin or big gin and by
// undercutting; then how many opponents each bot beats. While it plays, a
// line per finished game on stderr tells how long the rest will take.
//
//   dart run bin/evaluate.dart --players greedy,careful,patient,random
//       --games 1000 --seed 1 [--jobs N]
//
// The app's Thinking Neural bot against Careful:
//
//   dart run bin/evaluate.dart --players net-search:../app/assets/net/neural-bot.bin:../app/assets/net/hand-deal.bin,careful
//       --games 20 --seed 1
import 'dart:io';

import 'src/evaluate_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await evaluateCommand(args, stdout, stderr);
}
