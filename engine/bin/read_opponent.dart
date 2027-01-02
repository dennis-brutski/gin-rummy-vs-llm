// Adds to the worksheets of record_worksheets.dart what the opponent's moves
// tell about its cards, and the cards it really held.
//
//   read_opponent GUESSER IN.jsonl OUT.jsonl [JOBS]
//
// See src/read_opponent_command.dart for what a sheet gets.
import 'dart:io';

import 'src/read_opponent_command.dart';

Future<void> main(List<String> args) async {
  final code = await readOpponentCommand(args, stdout, stderr);
  await stdout.flush();
  // Not just exitCode: after an error other isolates may still work.
  exit(code);
}
