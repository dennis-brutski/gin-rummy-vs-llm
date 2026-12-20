import 'dart:math';

import 'actions.dart';
import 'fast_hand.dart';
import 'view.dart';

// What the opponent's turns say about the cards it can't be seen to hold. All
// cards are bits (see `fast_hand.dart`).

/// A finished turn of the opponent: the card it took or the one it refused by
/// drawing from the stock (0 if there was none), and the card it threw.
typedef OpponentTurn = ({int taken, int refused, int thrown});

/// How many random hands [imagineHand] picks from.
const _candidates = 60;

/// The weight of a hand for each point of surprise.
const _surpriseWeight = 0.1;

/// How much a turn counts compared to the one after it.
const _olderTurnWeight = 0.8;

/// Turns that count less than this are left out.
const _lowestTurnWeight = 0.05;

/// The turns the opponent has finished in this hand, oldest first.
List<OpponentTurn> opponentTurns(PlayerView view) {
  final turns = <OpponentTurn>[];
  var taken = 0;
  var refused = 0;
  // The card the previous move threw, so the one on offer.
  var offered = 0;
  for (final (:seat, :action) in view.history) {
    final thrown = action is Discard ? cardsToBits([action.card]) : 0;
    if (seat != view.seat) {
      switch (action) {
        case TakeUpcard(:final card) || TakeDiscard(:final card):
          (taken, refused) = (cardsToBits([card]), 0);
        case DrawStock():
          // After two passes nothing is on offer.
          (taken, refused) = (0, offered);
        case Discard():
          turns.add((taken: taken, refused: refused, thrown: thrown));
        case PassUpcard() || Knock() || Gin() || BigGin():
          break;
      }
    }
    offered = thrown;
  }
  return turns;
}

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
/// likelier the better they fit its [turns]. The candidates come from [deal]
/// if given (such as a guessing network's `HandDealer.deal`), else at random.
int imagineHand({
  required int known,
  required int unseen,
  required List<OpponentTurn> turns,
  required Random random,
  int Function(Random random)? deal,
}) {
  final cards = [
    for (final card in bitsToCards(unseen)) cardsToBits([card]),
  ];
  final missing = 10 - bitsToCards(known).length;
  int atRandom() {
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

  int candidate() => deal == null ? atRandom() : deal(random);
  if (turns.isEmpty) return candidate();

  final hands = [for (var i = 0; i < _candidates; i++) candidate()];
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
