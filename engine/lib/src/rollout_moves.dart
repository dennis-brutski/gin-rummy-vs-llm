// The two ways to choose the moves of a playout: Careful's rules and the
// network.
import 'dart:math';
import 'dart:typed_data';

import 'bots/net_layout.dart';
import 'bots/net_player.dart';
import 'careful_options.dart';
import 'careful_rules.dart';
import 'game.dart';
import 'net_weights.dart';
import 'rollout.dart';

/// Chooses as `CarefulPlayer(readsOpponent: false)` with these [options].
MoveChoice carefulMoves([CarefulOptions options = const CarefulOptions()]) =>
    (hand) => _carefulMove(hand, options);

/// Chooses the legal move that [net] scores highest, as [NetPlayer] does. The
/// hand must be one for the network.
MoveChoice netMoves(NetWeights net) => (hand) {
  final moves = hand.legalMoves();
  if (moves.length == 1) return moves.single;
  final scores = net.forward(fastNetFeatures(hand));
  return moves.reduce((best, m) => scores[m] > scores[best] ? m : best);
};

/// What the network sees of the seat to act in [hand], which must be one for
/// the network: [netFeatures] of its view.
Float64List fastNetFeatures(FastHand hand) {
  final (:known, :threw, :refused) = hand.shown!;
  final opponent = 1 - hand.turn;
  return netFeaturesOf(
    hand: hand.hand,
    pile: hand.pile,
    top: hand.top,
    known: known[opponent],
    threw: threw[opponent],
    refused: refused[opponent],
    taken: hand.taken,
    phase: hand.phase,
    mine: hand.scores[hand.turn],
    theirs: hand.scores[opponent],
    stockCount: hand.stockCount,
    thrown: hand.thrown,
    carefulMove: _carefulMove(hand, const CarefulOptions()),
  );
}

int _carefulMove(FastHand hand, CarefulOptions options) {
  if (hand.phase != Phase.discard) {
    if (hand.mayTake && carefulTakes(hand.hand, hand.top)) {
      return NetOutput.take.start;
    }
    return hand.phase == Phase.upcard
        ? NetOutput.pass.start
        : NetOutput.drawStock.start;
  }
  final (:move, :card) = carefulThrow(
    hand: hand.hand,
    pile: hand.pile,
    thrown: hand.thrown,
    taken: hand.taken,
    options: options,
    highestScore: max(hand.scores[0], hand.scores[1]),
  );
  final index = card.bitLength - 1;
  return switch (move) {
    CarefulMove.discard => NetOutput.discard.start + index,
    CarefulMove.knock => NetOutput.knock.start + index,
    CarefulMove.gin => NetOutput.gin.start + index,
    CarefulMove.bigGin => NetOutput.bigGin.start,
  };
}
