import 'careful_options.dart';
import 'fast_hand.dart';
import 'game.dart';

// The decisions of `CarefulPlayer`, on cards as bits (see `fast_hand.dart`):
// whether to take the face-up card, and what to do once it has drawn. The knock
// and discard formulas come from the best bot in "Knocking in the Game of Gin
// Rummy" (Maravich, Neller, Neller, AAAI 2021); here they are scaled to whole
// numbers, so that ties are exact.

/// Whether to take the face-up [card] (one bit) to the 10 cards of [hand]: only
/// if it joins a meld and lowers the deadwood. A card that merely replaces a
/// higher one is left: it costs a new card from the stock and shows the
/// opponent what the hand holds.
bool carefulTakes(int hand, int card) =>
    completingCards(hand) & card != 0 && lowersDeadwood(hand, card);

enum CarefulMove { discard, knock, gin, bigGin }

/// What to do with the 11 cards of [hand], and the card to throw (one bit; 0
/// for big gin).
///
/// [pile] is the discard pile, [thrown] the number of cards both players have
/// thrown in this hand so far, and [taken] the card that may not be thrown
/// this turn. [opponentHas] are the cards the opponent is known to hold and
/// [opponentThrew] those it has thrown in this hand; without them the
/// opponent is not read. [options] change the rules; [highestScore], the
/// higher game score before this hand, matters only to them.
({CarefulMove move, int card}) carefulThrow({
  required int hand,
  required int pile,
  required int thrown,
  int taken = 0,
  int opponentHas = 0,
  int opponentThrew = 0,
  CarefulOptions options = const CarefulOptions(),
  int highestScore = 0,
}) {
  if (deadwoodOf(hand) == 0) return (move: CarefulMove.bigGin, card: 0);

  final unseen = ~(hand | pile);
  var lowest = 0;
  var lowestDeadwood = 0;
  var best = 0;
  var bestValue = 0;
  for (var rest = hand & ~taken; rest != 0; rest &= rest - 1) {
    final card = rest & -rest;
    final kept = hand & ~card;
    final deadwood = deadwoodOf(kept);
    if (lowest == 0 ||
        deadwood < lowestDeadwood ||
        (deadwood == lowestDeadwood && _higher(card, lowest))) {
      lowest = card;
      lowestDeadwood = deadwood;
    }
    final value =
        _keepValue(deadwood, _count(completingCards(kept) & unseen), thrown) -
        300 * dangerOf(card, opponentHas: opponentHas, unseen: unseen) +
        100 * safetyOf(card, opponentThrew: opponentThrew) +
        (options.savedWeight == 0
            ? 0
            : options.savedWeight * pointsSaved(kept, unseen));
    if (best == 0 ||
        value > bestValue ||
        (value == bestValue && _higher(card, best))) {
      best = card;
      bestValue = value;
    }
  }

  if (lowestDeadwood == 0) return (move: CarefulMove.gin, card: lowest);
  if (lowestDeadwood <= mostKnockDeadwood &&
      (options.knocksAtEnd(highestScore) ||
          _knocks(lowestDeadwood, thrown, _ginCards(hand & ~lowest, unseen)))) {
    return (move: CarefulMove.knock, card: lowest);
  }
  return (move: CarefulMove.discard, card: best);
}

/// The deadwood points the cards of [unseen] that join a meld with the 10
/// cards of [kept] would save, added up: for each, the deadwood of [kept]
/// minus the lowest deadwood once it is drawn and a card thrown.
int pointsSaved(int kept, int unseen) {
  final deadwood = deadwoodOf(kept);
  var saved = 0;
  for (
    var draws = completingCards(kept) & unseen;
    draws != 0;
    draws &= draws - 1
  ) {
    final drawn = kept | (draws & -draws);
    var lowest = deadwood;
    for (var rest = kept; rest != 0; rest &= rest - 1) {
      final left = deadwoodOf(drawn & ~(rest & -rest));
      if (left < lowest) lowest = left;
    }
    saved += deadwood - lowest;
  }
  return saved;
}

/// How many cards of [opponentHas] could still form a 3-card meld with [card]
/// and a card of [unseen].
int dangerOf(int card, {required int opponentHas, required int unseen}) {
  var danger = 0;
  for (var rest = opponentHas; rest != 0; rest &= rest - 1) {
    final held = rest & -rest;
    if (completingCards(card | held) & unseen != 0) danger++;
  }
  return danger;
}

/// 2 if the opponent has thrown a card of the same rank as [card], plus 1 if
/// it has thrown a direct neighbour in the same suit.
int safetyOf(int card, {required int opponentThrew}) {
  var safety = 0;
  final rank = _rankOf(card);
  for (var rest = opponentThrew; rest != 0; rest &= rest - 1) {
    if (_rankOf(rest & -rest) == rank) safety = 2;
  }
  final below = rank > 1 ? card >> 1 : 0;
  final above = rank < 13 ? card << 1 : 0;
  if (opponentThrew & (below | above) != 0) safety++;
  return safety;
}

/// 100 × (−D − 0.16·D·t + 0.24·H·max(0, 15 − t)).
int _keepValue(int deadwood, int completing, int thrown) =>
    -100 * deadwood -
    16 * deadwood * thrown +
    24 * completing * (thrown < 15 ? 15 - thrown : 0);

/// 1000 × (25.878 − 0.152·D² − 1.148·t − 1.202·G²) > 0.
bool _knocks(int deadwood, int thrown, int ginCards) =>
    25878 -
        152 * deadwood * deadwood -
        1148 * thrown -
        1202 * ginCards * ginCards >
    0;

/// How many cards of [unseen] give gin when drawn to the 10 cards of [hand],
/// which is not gin yet.
int _ginCards(int hand, int unseen) {
  var count = 0;
  // Only a card that joins a meld can give gin.
  for (
    var draws = completingCards(hand) & unseen;
    draws != 0;
    draws &= draws - 1
  ) {
    final drawn = hand | (draws & -draws);
    for (var rest = hand; rest != 0; rest &= rest - 1) {
      if (deadwoodOf(drawn & ~(rest & -rest)) == 0) {
        count++;
        break;
      }
    }
  }
  return count;
}

/// Greedy's tie rule: higher points, then higher rank. Points never fall as
/// the rank rises, so the rank decides alone.
bool _higher(int a, int b) => _rankOf(a) > _rankOf(b);

int _rankOf(int card) => (card.bitLength - 1) % 13 + 1;

int _count(int bits) {
  var count = 0;
  for (var rest = bits; rest != 0; rest &= rest - 1) {
    count++;
  }
  return count;
}
