import 'actions.dart';
import 'card.dart';
import 'fast_hand.dart';
import 'game.dart';
import 'seat_knowledge.dart';
import 'view.dart';

/// What a player can count about a move: the deadwood points it leaves, how
/// many unseen cards would then complete a meld, and in how many melds of
/// three the opponent could use the thrown card (0 to 6).
typedef MoveFacts = ({int deadwood, int useful, int danger});

/// The facts of [move], from nothing but what the player has [seen].
///
/// Those of a knock or gin are those of its discard, those of taking the
/// face-up card are those of the best discard after it.
MoveFacts factsAfter(SeatKnowledge seen, Action move) => switch (move) {
  Discard(:final card) ||
  Knock(discard: final card) ||
  Gin(discard: final card) => _afterThrow(seen, seen.hand, cardToBit(card)),
  TakeUpcard(:final card) || TakeDiscard(:final card) => _afterTake(seen, card),
  DrawStock() || PassUpcard() || BigGin() => (
    deadwood: deadwoodOf(seen.hand),
    useful: _useful(seen, seen.hand),
    danger: 0,
  ),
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
  MoveFacts? best;
  for (final card in bitsToCards(seen.hand)) {
    final facts = _afterThrow(seen, hand, cardToBit(card));
    if (best == null ||
        facts.deadwood < best.deadwood ||
        facts.deadwood == best.deadwood && facts.useful > best.useful) {
      best = facts;
    }
  }
  return best!;
}

MoveFacts _afterThrow(SeatKnowledge seen, int hand, int thrown) {
  final kept = hand & ~thrown;
  return (
    deadwood: deadwoodOf(kept),
    useful: _useful(seen, kept),
    danger: _danger(seen, thrown),
  );
}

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
