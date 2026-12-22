// Plays a local GGUF model in score mode against Careful (even game seeds) and
// Patient (odd), game seeds from --seed on, and writes up to 8 of the model's
// own decisions from each game, until --count positions are kept: no two
// alike, at least a fifth offering a knock or gin. One JSON object per line,
// without labels: engine/bin/label.dart adds the Teacher's. Each game prints a
// progress line and appends its kept positions to --out at once, so a run that
// stops early leaves the positions so far. Game seeds must stay below 9000000:
// reaching it stops with exit code 1, keeping the positions written.
//
//   dart run bin/own_positions.dart --model <path|url|hf://…> --count N
//       --seed S [--rules no|yes] --out positions.jsonl
//
// --device gpu runs the model on a GPU backend (CUDA or Vulkan): faster, but GPU
// arithmetic can differ slightly from the CPU's, so a rare move may differ from
// the phone's. Use it for speed (game tests, value lost), not exact replays.
import 'dart:io';

import 'package:gin_llm/commands.dart';

import 'src/open_model.dart';

Future<void> main(List<String> args) async {
  exitCode = await ownPositionsCommand(args, stdout, stderr, openModel);
}
