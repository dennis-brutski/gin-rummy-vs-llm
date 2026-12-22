// Writes a local GGUF model's letter probabilities for the first positions of a
// prompted file (the llm package's bin/prompts.dart), in score mode, one line
// each: {"seed": …, "letters": [...], "probabilities": [...]}, in letter order.
// The same lines as train/probs.py, for train/compare_probs.py.
//
//   dart run bin/probs.dart --model base-F16.gguf --positions choose.prompted.jsonl
//       --rules no --count 100 --out llamadart.jsonl
//
// --device gpu runs the model on a GPU backend (Vulkan): faster, but GPU
// arithmetic can differ slightly from the CPU's, so a rare move may differ from
// the phone's. Use it for speed (game tests, value lost), not exact replays.
import 'dart:io';

import 'package:gin_llm/commands.dart';

import 'src/open_model.dart';

Future<void> main(List<String> args) async {
  exitCode = await probsCommand(args, stdout, stderr, openModel);
}
