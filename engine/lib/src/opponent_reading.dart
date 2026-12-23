import 'dart:math';

import 'fast_hand.dart';
import 'seat_knowledge.dart';

// What the opponent's turns say about the cards it can't be seen to hold. All
// cards are bits (see `fast_hand.dart`).

/// How many random hands [imagineHand] picks from.
const _candidates = 60;

/// The weight of a hand for each point of surprise.
const _surpriseWeight = 0.1;

/// How much a turn counts compared to the one after it.
const _olderTurnWeight = 0.8;

/// Turns that count less than this are left out.
const _lowestTurnWeight = 0.05;

/// How badly the 10 cards of [hand] fit the opponent's [turns], oldest first:
/// a point for each choice that makes no sense with them, less for older turns.
double surpriseOf(int hand, List<OpponentTurn> turns) {
  var surprise = 0.0;
  var weight = 1.0;
  for (final turn in turns.reversed) {
    if (weight < _lowestTurnWeight) break;
    surprise += weight * _pointsOf(hand, turn);
    weight *= _olderTurnWeight;
  }
  return surprise;
}

int _pointsOf(int hand, OpponentTurn turn) {
  final (:taken, :refused, :thrown) = turn;
  var points = 0;
  if (hand & thrown == 0) {
    if (hand & taken != 0 &&
        deadwoodOf(hand) >= deadwoodOf(hand & ~taken | thrown)) {
      points++;
    }
    if (lowersDeadwood(hand, thrown, keep: taken)) points++;
  }
  if (refused != 0 && hand & refused == 0 && lowersDeadwood(hand, refused)) {
    points++;
  }
  return points;
}

/// 10 cards the opponent may hold: those of [known] and some of [unseen],
/// likelier the better they fit its [turns].
int imagineHand({
  required int known,
  required int unseen,
  required List<OpponentTurn> turns,
  required Random random,
}) {
  final cards = [
    for (final card in bitsToCards(unseen)) cardsToBits([card]),
  ];
  final missing = 10 - bitsToCards(known).length;
  int deal() {
    var hand = known;
    for (var i = 0; i < missing; i++) {
      final j = i + random.nextInt(cards.length - i);
      final card = cards[j];
      cards[j] = cards[i];
      cards[i] = card;
      hand |= card;
    }
    return hand;
  }

  if (turns.isEmpty) return deal();

  final hands = [for (var i = 0; i < _candidates; i++) deal()];
  final weights = [
    for (final hand in hands)
      pow(_surpriseWeight, surpriseOf(hand, turns)).toDouble(),
  ];
  var rest = random.nextDouble() * weights.reduce((a, b) => a + b);
  for (var i = 0; i < hands.length; i++) {
    rest -= weights[i];
    if (rest < 0) return hands[i];
  }
  // Only rounding leads here.
  return hands.last;
}
