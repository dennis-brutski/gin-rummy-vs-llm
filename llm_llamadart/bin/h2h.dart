// Two local GGUF models head to head on the GPU (score mode, no rules): GAMES
// seeds from SEED (or the GAMES seeds of a comma list) with A in seat 0, then the same seeds with B in seat 0. Logs
// every decision and prints games won, points per game and, seed by seed,
// which model won in both seats. A game won with a fallback move counts as a
// win for neither.
//
//   dart run bin/h2h.dart A.gguf B.gguf SEED GAMES OUT.jsonl
//   dart run bin/h2h.dart A.gguf B.gguf 9400006,9400010 2 OUT.jsonl
import 'dart:io';

import 'package:gin_llm/commands.dart';

import 'src/open_model.dart';

Future<void> main(List<String> args) async {
  exitCode = await h2hCommand(args, stdout, stderr, openModel);
}
