import 'dart:collection';

import 'game.dart';
import 'rollout.dart';
import 'rollout_moves.dart';

/// How often each result comes up when two Carefuls, without reading each
/// other, play the first hand of `newGame` for [hands] seeds from [seed] on.
///
/// By points, lowest first: positive if the dealer wins the hand, negative if
/// the other seat does, 0 for a drawn hand.
Map<int, int> countHandOutcomes({required int hands, required int seed}) {
  final counts = SplayTreeMap<int, int>();
  for (var i = 0; i < hands; i++) {
    final points = _playFirstHand(seed + i);
    counts[points] = (counts[points] ?? 0) + 1;
  }
  return counts;
}

/// What the first hand of `newGame(seed)` brings its dealer.
int _playFirstHand(int seed) {
  final s = newGame(seed);
  return FastHand.dealt(s).playOut(_careful, s.dealer);
}

final _careful = carefulMoves();
