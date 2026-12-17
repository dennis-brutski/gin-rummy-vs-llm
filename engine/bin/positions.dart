// Writes positions, one JSON object per line. The same arguments always give
// the same file, for any number of --jobs. With --teacher each line also has
// the Teacher's action and its value for every legal one, from that many deals.
//
// --set eval (the default): one decision from each of --count Greedy against
// Careful games, game seeds from --seed (default 9000000); every game seed
// must lie in 9000000 to 9999999.
//
// --set train: games of Careful and Patient with some random moves, game seeds
// from --seed (default 1) on, up to 8 decisions each, until --count positions
// are kept: no two alike, at least a fifth offering a knock or gin. Game seeds
// must stay below 9000000: reaching it stops with exit code 1 and no file.
//
//   dart run bin/positions.dart --count 2000 --seed 9000000
//       --out positions.jsonl [--set eval|train] [--teacher 160] [--jobs N]
import 'dart:io';

import 'src/positions_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await positionsCommand(args, stdout, stderr);
}
