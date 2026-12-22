// Finds the positions of model A's own games where model B would play another
// move. Reads the `type: decision` records of match.dart decision logs (every
// --in file in order, other records skipped), rebuilds each position, skips
// positions with one legal action and drops a position whose line equals an
// earlier one. B scores each position in score mode; a position is kept when
// B's move differs from the record's. A fallback by B counts as no
// disagreement. The kept positions are written as the engine's
// own_positions.dart writes them, so label.dart reads the file unchanged.
//
// A record with a game seed kept for evaluation (9000000 or more), a missing
// field, or a `legal` that differs from the legal actions of its position stops
// the run with exit code 1 and no file, before the model is loaded.
//
//   dart run bin/disagreements.dart --model B.gguf
//       --in a-careful.jsonl,a-patient.jsonl --out disagreements.jsonl
//       --rules no [--device cpu|gpu]
//
// --device gpu runs the model on a GPU backend (Vulkan): faster, but GPU
// arithmetic can differ slightly from the CPU's, so a rare move may differ from
// the phone's. Use it for speed (game tests, value lost), not exact replays.
import 'dart:io';

import 'package:gin_llm/commands.dart';

import 'src/open_model.dart';

Future<void> main(List<String> args) async {
  exitCode = await disagreementsCommand(args, stdout, stderr, openModel);
}
