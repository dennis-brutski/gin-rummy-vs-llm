// Spike: what the finished hands of this game showed about the opponent, as inputs of the guessing network.
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'fast_net.dart';

const memoryInputs = 12;

/// Both hands are on the table after a knock or gin; after a hand without a winner only that is known.
final class OpponentMemory {
  int _drawn = 0, _theirs = 0, _gins = 0, _highKnocks = 0, _ours = 0, _couldKnock = 0;
  int _knockPoints = 0, _theirTurns = 0, _heldPoints = 0, _ourTurns = 0;

  /// [s] has just ended a hand; [me] is the seat of the player who remembers.
  void sawHand(GameState s, int me) {
    final r = s.lastHand!;
    if (r.knocker == null) {
      _drawn++;
      return;
    }
    final turns = s.history.where((m) => m.seat == r.knocker && m.action is Discard).length;
    final points = deadwoodOf(cardsToBits(s.hands[1 - me]));
    if (r.knocker == me) {
      _ours++;
      _ourTurns += turns;
      _heldPoints += points;
      if (points <= 10) _couldKnock++;
    } else {
      _theirs++;
      _theirTurns += turns;
      if (r.kind == EndKind.knock) {
        _knockPoints += points;
        if (points > 5) _highKnocks++;
      } else {
        _gins++;
      }
    }
  }

  /// Between 0 and 1; all 0 in the first hand.
  Float64List features() {
    double of(num x, num most) => min(1, x / most);
    double mean(int sum, int n, int most) => n == 0 ? 0 : of(sum / n, most);
    return Float64List.fromList([
      of(_drawn, 3), of(_theirs, 6), of(_gins, 6), of(_highKnocks, 6), of(_ours, 6), of(_couldKnock, 6), //
      mean(_knockPoints, _theirs - _gins, 10), mean(_theirTurns, _theirs, 15), mean(_heldPoints, _ours, 50), mean(_ourTurns, _ours, 15),
      mean(_gins, _theirs, 1), mean(_couldKnock, _ours, 1),
    ]);
  }
}

/// The card-by-card guessing network at [path], with or without the inputs of [OpponentMemory].
FastNet loadGuesser(String path) {
  for (final inputs in [guessInputs + memoryInputs + 53, guessInputs + 53]) {
    try {
      return FastNet(NetWeights.load(path, inputs: inputs, outputs: guessOutputs), inputs: inputs, outputs: guessOutputs);
    } on ArgumentError {
      if (inputs == guessInputs + 53) rethrow;
    }
  }
  throw StateError('unreachable');
}

/// The inputs [guesser] takes for [view].
Float64List guesserFeatures(FastNet guesser, PlayerView view, OpponentMemory memory) => Float64List.fromList([
  ...guessFeatures(view),
  if (guesser.inputs > guessInputs + 53) ...memory.features(),
]);
