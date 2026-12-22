// SPIKE (throwaway): plays games for train/net/self_play.py.
//
//   self_play --net a.gnn --opponents self,b.gnn,careful --games N --seed S
//       [--out DIR] [--jobs N]
//
// Game i meets opponent i modulo their number. With --out the networks draw
// their moves by chance and every decision of `a.gnn` (of both seats against
// `self`) goes to DIR/<job>.bin; without it they play their best move and each
// deal is played from both seats. Prints one JSON line with the results.
import 'dart:io';

import 'src/self_play_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await selfPlayCommand(args, stdout, stderr);
}
