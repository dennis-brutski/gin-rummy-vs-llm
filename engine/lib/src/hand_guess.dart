// The guessing network: how likely each unseen card is in the opponent's hand.
// Trained in train/net/train_guess.py on the real hands. Its inputs are the
// same in training and play: change them only with new weights.
import 'dart:math';
import 'dart:typed_data';

import 'card.dart';
import 'fast_hand.dart';
import 'game.dart';
import 'guess_layout.dart';
import 'net_weights.dart';
import 'seat_knowledge.dart';
import 'view.dart';

/// For every card, in deck order, the chance that the player of [view] thinks
/// its opponent holds it, by the guessing network [net]: 1 for the cards it
/// must hold, 0 for cards that aren't unseen. The chances add up to
/// [handSize], the opponent's number of cards: 11 while it discards.
Map<Card, double> guessChances(
  PlayerView view,
  NetWeights net, {
  int handSize = 10,
}) {
  final seen = SeatKnowledge.of(view);
  return holdingChances(
    known: seen.opponentHolds,
    unseen: seen.unseen,
    outputs: net.forward(guessFeatures(seen)),
    handSize: handSize,
  );
}

/// The inputs of the network for a player who knows [seen], placed as
/// [GuessInput] says.
Float64List guessFeatures(SeatKnowledge seen) {
  final SeatKnowledge(:view, opponentTurns: turns) = seen;
  final x = Float64List(guessInputs);
  GuessInput.hand.setCards(x, seen.hand);
  GuessInput.discardPile.setCards(x, seen.pile);
  GuessInput.discardTop.setCards(x, seen.top);
  GuessInput.opponentHolds.setCards(x, seen.opponentHolds);
  GuessInput.unseen.setCards(x, seen.unseen);
  GuessInput.passedUpcard.setCards(x, seen.opponentPassed);
  for (final (i, (:taken, :refused, :thrown)) in turns.indexed) {
    final age = turns.length - 1 - i;
    final recent = pow(0.8, age).toDouble();
    GuessInput.threw.setCards(x, thrown);
    GuessInput.threwRecent.setCards(x, thrown, recent);
    GuessInput.refused.setCards(x, refused);
    GuessInput.refusedRecent.setCards(x, refused, recent);
    GuessInput.took.setCards(x, taken);
    GuessInput.tookRecent.setCards(x, taken, recent);
    if (age < GuessInput.lastTurns.length) {
      final blocks = GuessInput.lastTurns[age];
      blocks.threw.setCards(x, thrown);
      blocks.refused.setCards(x, refused);
      blocks.took.setCards(x, taken);
    }
  }
  final phaseAt = switch (view.phase) {
    Phase.upcard => 0,
    Phase.draw => 1,
    _ => 2,
  };
  x[GuessInput.phase.start + phaseAt] = 1;
  x[GuessInput.stock.start] = view.stockCount / 31;
  x[GuessInput.thrown.start] = seen.thrown / 30;
  x[GuessInput.missing.start] = seen.missing / 10;
  x[GuessInput.scores.start] = view.scores[view.seat] / 100;
  x[GuessInput.scores.start + 1] = view.scores[1 - view.seat] / 100;
  return x;
}

/// For every card, in deck order, the chance that a hand of [handSize] cards
/// holds it: 1 for the [known] cards (bits), 0 for cards that aren't [unseen].
/// The hand has the known cards and unseen ones; it is as likely as the product
/// of e^output over its cards, among all hands of that size: the chance
/// train_guess.py trains on. [outputs] are the network's, by card bit.
Map<Card, double> holdingChances({
  required int known,
  required int unseen,
  required List<double> outputs,
  int handSize = 10,
}) {
  final missing = max(0, handSize - bitsToCards(known).length);
  final cards = [
    for (var rest = unseen; rest != 0; rest &= rest - 1) rest & -rest,
  ];
  final odds = [for (final card in cards) exp(outputs[card.bitLength - 1])];
  // sums[i][k]: the odds of every choice of k cards from card i on, added up.
  final sums = List.generate(
    cards.length + 1,
    (_) => Float64List(missing + 1)..[0] = 1,
  );
  for (var i = cards.length - 1; i >= 0; i--) {
    for (var k = 1; k <= missing; k++) {
      sums[i][k] = sums[i + 1][k] + odds[i] * sums[i + 1][k - 1];
    }
  }

  final chances = {for (final card in fullDeck()) card: 0.0};
  for (final card in bitsToCards(known)) {
    chances[card] = 1;
  }
  // before[k]: the odds of every choice of k cards before card i, added up.
  var before = Float64List(missing + 1)..[0] = 1;
  final total = sums[0][missing];
  for (final (i, card) in bitsToCards(unseen).indexed) {
    var withIt = 0.0;
    for (var k = 0; k < missing; k++) {
      withIt += before[k] * sums[i + 1][missing - 1 - k];
    }
    chances[card] = odds[i] * withIt / total;
    final next = Float64List(missing + 1)..[0] = 1;
    for (var k = 1; k <= missing; k++) {
      next[k] = before[k] + odds[i] * before[k - 1];
    }
    before = next;
  }
  return chances;
}
