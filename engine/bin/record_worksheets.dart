// Records whole hands that the best bot plays against itself as worksheets:
// what a player saw, the facts of its candidate moves, its chance to win after
// each, and its move.
//
//   record_worksheets NET GUESSER GAMES FIRST_SEED JOBS OUT.jsonl [JUDGE_EVERY]
//
// See src/record_worksheets_command.dart for the environment and the files,
// and src/worksheet_hand.dart for a line of OUT.jsonl.
import 'dart:io';

import 'src/record_worksheets_command.dart';

Future<void> main(List<String> args) async {
  final code = await recordWorksheetsCommand(
    args,
    stdout,
    stderr,
    Platform.environment,
  );
  await stdout.flush();
  // Not just exitCode: after an error other isolates may still play.
  exit(code);
}
