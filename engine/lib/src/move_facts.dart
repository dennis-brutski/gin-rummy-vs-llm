import 'dart:math';

import 'actions.dart';
import 'card.dart';
import 'fast_hand.dart';
import 'game.dart';
import 'seat_knowledge.dart';
import 'view.dart';

/// What a player can count about a move: the deadwood points it leaves, how
/// many unseen cards would then complete a meld, and in how many melds of
/// three the opponent could use the thrown card (0 to 6).
///
/// Then a look at the next card it draws: how many unseen cards would let it
/// knock, how many would give gin, and the deadwood after the best throw,
/// averaged over all unseen cards and rounded.
typedef MoveFacts = ({
  int deadwood,
  int useful,
  int danger,
  int knock,
  int gin,
  int next,
});

/// The facts of [move], from nothing but what the player has [seen].
///
/// Those of a knock or gin are those of its discard, those of taking the
/// face-up card are those of the best discard after it.
MoveFacts factsAfter(SeatKnowledge seen, Action move) => switch (move) {
  Discard(:final card) ||
  Knock(discard: final card) ||
  Gin(discard: final card) => _afterThrow(seen, seen.hand, cardToBit(card)),
  TakeUpcard(:final card) || TakeDiscard(:final card) => _afterTake(seen, card),
  DrawStock() || PassUpcard() || BigGin() => _facts(seen, seen.hand, 0),
};

/// Whether the player of [view], with the moves [legal], has something to
/// think about: a throw without gin, or a face-up card that makes a meld.
bool isRealDecision(PlayerView view, List<Action> legal) {
  if (view.phase == Phase.discard) {
    return !legal.any((a) => a is Gin || a is BigGin);
  }
  for (final move in legal) {
    if (move case TakeUpcard(:final card) || TakeDiscard(:final card)) {
      return completingCards(cardsToBits(view.hand)) & cardToBit(card) != 0;
    }
  }
  return false;
}

/// The facts after the best throw once [taken] is in the hand: the one with
/// the least deadwood, then the most useful cards, then the first.
MoveFacts _afterTake(SeatKnowledge seen, Card taken) {
  final hand = seen.hand | cardToBit(taken);
  ({int thrown, int deadwood, int useful})? best;
  for (final card in bitsToCards(seen.hand)) {
    final thrown = cardToBit(card), kept = hand & ~thrown;
    final deadwood = deadwoodOf(kept), useful = _useful(seen, kept);
    if (best == null ||
        deadwood < best.deadwood ||
        deadwood == best.deadwood && useful > best.useful) {
      best = (thrown: thrown, deadwood: deadwood, useful: useful);
    }
  }
  return _afterThrow(seen, hand, best!.thrown);
}

MoveFacts _afterThrow(SeatKnowledge seen, int hand, int thrown) =>
    _facts(seen, hand & ~thrown, _danger(seen, thrown));

MoveFacts _facts(SeatKnowledge seen, int kept, int danger) {
  final deadwood = deadwoodOf(kept);
  var knock = 0, gin = 0, sum = 0, cards = 0;
  for (final drawn in bitsToCards(seen.unseen)) {
    final left = _leastDeadwood(kept | cardToBit(drawn));
    if (left <= 10) knock++;
    if (left == 0) gin++;
    sum += left;
    cards++;
  }
  return (
    deadwood: deadwood,
    useful: _useful(seen, kept),
    danger: danger,
    knock: knock,
    gin: gin,
    next: cards == 0 ? deadwood : (sum / cards).round(),
  );
}

/// The deadwood of [hand] after its best throw.
int _leastDeadwood(int hand) => [
  for (final card in bitsToCards(hand)) deadwoodOf(hand & ~cardToBit(card)),
].reduce(min);

int _useful(SeatKnowledge seen, int hand) =>
    bitsToCards(completingCards(hand) & seen.unseen).length;

/// The sets and runs of three with [thrown] whose other two cards the opponent
/// may hold.
int _danger(SeatKnowledge seen, int thrown) {
  final theirs = bitsToCards(seen.unseen | seen.opponentHolds);
  var count = 0;
  for (final (i, a) in theirs.indexed) {
    for (final b in theirs.skip(i + 1)) {
      if (completingCards(cardsToBits([a, b])) & thrown != 0) count++;
    }
  }
  return count;
}
