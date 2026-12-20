// Position lines to the guessing network's training data, one JSON line each:
// `s` the game seed, `i` and `f` the inputs that are not 0, `h` the opponent's
// cards that the player can't know.
//
//   dart run bin/guess_data.dart positions.jsonl guess-data.jsonl
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/hand_guess.dart';

Future<void> main(List<String> args) async {
  final out = File(args[1]).openWrite();
  final lines = File(args[0])
      .openRead()
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  await for (final text in lines) {
    final s = stateFromPositionLine(jsonDecode(text) as Map<String, Object?>);
    final view = viewFor(s, s.turn);
    final x = guessFeatures(view);
    final held = cardsToBits(s.hands[1 - s.turn]) & unseenCards(view);
    out.writeln(
      jsonEncode({
        's': s.seed,
        'i': [
          for (final (k, v) in x.indexed)
            if (v != 0) k,
        ],
        'f': [
          for (final v in x)
            if (v != 0) v,
        ],
        'h': [
          for (final c in bitsToCards(held)) cardsToBits([c]).bitLength - 1,
        ],
      }),
    );
  }
  await out.close();
}
