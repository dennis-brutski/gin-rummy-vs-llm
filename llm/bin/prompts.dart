// Adds to every line of a position file the prompt a model sees there, so
// training reads the very text the game sends, letter order included. Each
// line keeps its keys and gains, at the end: prompt_version, system (the rules
// text), user, and letters (the action ids, letter A first). The short form is
// the same line without system: its user text is identical.
//
//   dart run bin/prompts.dart --in positions.jsonl --out prompted.jsonl
import 'dart:io';

import 'src/prompts_command.dart';

Future<void> main(List<String> args) async {
  exitCode = await promptsCommand(args, stdout, stderr);
}
