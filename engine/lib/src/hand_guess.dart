// The guessing network: how likely each unseen card is in the opponent's hand.
// Trained in train/net/train_guess.py on the real hands. Its inputs are the
// same in training and play: change them only with new weights.
import 'dart:math';
import 'dart:typed_data';

import 'actions.dart';
import 'bots/net_player.dart';
import 'card.dart';
import 'fast_hand.dart';
import 'game.dart';
import 'known_cards.dart';
import 'opponent_reading.dart';
import 'view.dart';

/// Blocks of 52 cards, in this order: own hand, discard pile, its top, cards
/// the opponent must hold, unseen cards, the upcard it passed; then what it
/// threw, refused and took, each as 1 and as 0.8 per turn since; then the
/// same three for each of its last 3 turns, the newest first.
const _blocks = 6 + 6 + 9;

/// [_blocks], the phase (3), stock, cards thrown, missing cards and scores (2).
const guessInputs = 52 * _blocks + 8;

/// One output per card: the higher, the likelier the opponent holds it.
const guessOutputs = 52;

/// The unseen cards of [view]: in the stock or the opponent's hand.
int unseenCards(PlayerView view) =>
    cardsToBits(fullDeck()) &
    ~cardsToBits(view.hand) &
    ~cardsToBits(view.discardPile) &
    ~cardsToBits(knownOpponentCards(view));

/// For each card (by bit index), the chance that the player of [view] thinks
/// its opponent holds it, by the guessing network [net]: 1 for the cards it
/// must hold, 0 for cards that aren't unseen. The chances add up to
/// [handSize], the opponent's number of cards: 11 while it discards.
Float64List guessChances(
  PlayerView view,
  NetWeights net, {
  int handSize = 10,
}) => HandDealer(
  known: cardsToBits(knownOpponentCards(view)),
  unseen: unseenCards(view),
  outputs: net.forward(guessFeatures(view)),
  handSize: handSize,
).chances();

/// The inputs of the network for [view].
Float64List guessFeatures(PlayerView view) {
  final x = Float64List(guessInputs);
  void put(int block, int cards, [double value = 1]) {
    for (var rest = cards; rest != 0; rest &= rest - 1) {
      x[block * 52 + (rest & -rest).bitLength - 1] = value;
    }
  }

  final known = cardsToBits(knownOpponentCards(view));
  put(0, cardsToBits(view.hand));
  put(1, cardsToBits(view.discardPile));
  if (view.discardPile.isNotEmpty) put(2, cardsToBits([view.discardPile.last]));
  put(3, known);
  put(4, unseenCards(view));
  if (view.history.any((m) => m.seat != view.seat && m.action is PassUpcard)) {
    put(5, _upcard(view));
  }
  final turns = opponentTurns(view);
  for (final (i, (:taken, :refused, :thrown)) in turns.indexed) {
    final age = turns.length - 1 - i;
    for (final (kind, cards) in [thrown, refused, taken].indexed) {
      put(6 + 2 * kind, cards);
      put(7 + 2 * kind, cards, pow(0.8, age).toDouble());
      if (age < 3) put(12 + 3 * age + kind, cards);
    }
  }
  const at = 52 * _blocks;
  x[at +
          switch (view.phase) {
            Phase.upcard => 0,
            Phase.draw => 1,
            _ => 2,
          }] =
      1;
  x[at + 3] = view.stockCount / 31;
  x[at + 4] = view.history.where((m) => m.action is Discard).length / 30;
  x[at + 5] = (10 - bitsToCards(known).length) / 10;
  x[at + 6] = view.scores[view.seat] / 100;
  x[at + 7] = view.scores[1 - view.seat] / 100;
  return x;
}

/// The hand's first face-up card. Once taken, the move that took it names it;
/// until then it lies at the bottom of the pile.
int _upcard(PlayerView view) {
  for (final (seat: _, :action) in view.history) {
    if (action case TakeUpcard(:final card)) return cardsToBits([card]);
  }
  return view.discardPile.isEmpty ? 0 : cardsToBits([view.discardPile.first]);
}

/// Deals the opponent's missing cards from the unseen ones: [handSize] cards in
/// all, 10 or 11 while it discards. A hand is as
/// likely as the product of e^output over its cards, among all hands of that
/// size: the chance train_guess.py trains on.
final class HandDealer {
  HandDealer({
    required this.known,
    required int unseen,
    required List<double> outputs,
    int handSize = 10,
  }) : missing = max(0, handSize - bitsToCards(known).length),
       _cards = [
         for (var rest = unseen; rest != 0; rest &= rest - 1) rest & -rest,
       ] {
    _odds = [for (final card in _cards) exp(outputs[card.bitLength - 1])];
    // _sums[i][k]: the odds of every choice of k cards from card i on, added up.
    _sums = List.generate(
      _cards.length + 1,
      (_) => Float64List(missing + 1)..[0] = 1,
    );
    for (var i = _cards.length - 1; i >= 0; i--) {
      for (var k = 1; k <= missing; k++) {
        _sums[i][k] = _sums[i + 1][k] + _odds[i] * _sums[i + 1][k - 1];
      }
    }
  }

  final int known;

  /// How many cards of the hand are not [known].
  final int missing;
  final List<int> _cards;
  late final List<double> _odds;
  late final List<Float64List> _sums;

  /// The hand: [known] and [missing] dealt ones.
  int deal(Random random) {
    var hand = known;
    var left = missing;
    for (var i = 0; left > 0; i++) {
      final held = _odds[i] * _sums[i + 1][left - 1];
      if (random.nextDouble() * _sums[i][left] < held) {
        hand |= _cards[i];
        left--;
      }
    }
    return hand;
  }

  /// For each card (by bit index), the chance that [deal] gives it: 1 for the
  /// [known] cards, 0 for cards that aren't unseen.
  Float64List chances() {
    final out = Float64List(52);
    for (var rest = known; rest != 0; rest &= rest - 1) {
      out[(rest & -rest).bitLength - 1] = 1;
    }
    // before[k]: the odds of every choice of k cards before card i, added up.
    var before = Float64List(missing + 1)..[0] = 1;
    final total = _sums[0][missing];
    for (final (i, card) in _cards.indexed) {
      var withIt = 0.0;
      for (var k = 0; k < missing; k++) {
        withIt += before[k] * _sums[i + 1][missing - 1 - k];
      }
      out[card.bitLength - 1] = _odds[i] * withIt / total;
      final next = Float64List(missing + 1)..[0] = 1;
      for (var k = 1; k <= missing; k++) {
        next[k] = before[k] + _odds[i] * before[k - 1];
      }
      before = next;
    }
    return out;
  }

  /// The logarithm of the chance that [deal] gives [hand].
  double logChance(int hand) {
    var sum = -log(_sums[0][missing]);
    for (final (i, card) in _cards.indexed) {
      if (hand & card != 0) sum += log(_odds[i]);
    }
    return sum;
  }
}
