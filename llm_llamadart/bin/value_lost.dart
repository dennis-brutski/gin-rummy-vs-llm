// Measures a local GGUF model on labelled positions, in score mode: the
// Teacher's highest value minus the value of the move it plays, in points,
// averaged over the positions and by kind of decision; then its fallbacks and
// seconds per decision. A fallback counts with the value of Greedy's move. The
// file needs the Teacher's values (the engine's positions.dart with --teacher).
//
//   dart run bin/value_lost.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf
//       --positions positions.jsonl --rules yes
//
// --device gpu runs the model on a GPU backend (Vulkan): faster, but GPU
// arithmetic can differ slightly from the CPU's, so a rare move may differ from
// the phone's. Use it for speed (game tests, value lost), not exact replays.
import 'dart:io';

import 'package:gin_llm/commands.dart';

import 'src/open_model.dart';

Future<void> main(List<String> args) async {
  exitCode = await valueLostCommand(args, stdout, stderr, openModel);
}
