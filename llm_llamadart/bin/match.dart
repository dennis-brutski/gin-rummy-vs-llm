// Plays a local GGUF model against a bot, logs every decision, and prints the
// model's wins with a 95% Wilson interval (a game with a fallback move never
// counts as a win), points per game, gin and undercut shares, hands won, and its
// seconds per decision.
//
// Hands won is a second measure next to games won: the model's share of the
// hands someone won, with a 95% Wilson interval, drawn hands left out. Games
// with a fallback count as they are. Hands in the same game are not
// independent, so the hands interval is a little too narrow.
//
//   dart run bin/match.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf
//       --vs careful --mode json_action --rules yes --games 20 --seed 1
//       --out decisions.jsonl
//
// --device gpu runs the model on a GPU backend (Vulkan): faster, but GPU
// arithmetic can differ slightly from the CPU's, so a rare move may differ from
// the phone's. Use it for speed (game tests, value lost), not exact replays.
import 'dart:io';

import 'package:gin_llm/commands.dart';

import 'src/open_model.dart';

Future<void> main(List<String> args) async {
  exitCode = await matchCommand(args, stdout, stderr, openModel);
}
