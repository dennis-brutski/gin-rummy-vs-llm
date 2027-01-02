import 'card.dart';
import 'fast_hand.dart';
import 'seat_knowledge.dart';

/// Something the opponent did in plain sight: took a card it still holds,
/// threw one, or refused one by passing or drawing from the stock.
enum Clue { took, threw, refused }

/// At most three things the opponent did that tell whether it could use
/// [card], the most telling first.
///
/// It took a card of the same rank (then also a neighbour of that card it
/// threw, so that it can't want a run with it); took one of the same suit at
/// most two ranks away; threw such cards; refused such cards. The latest come
/// first within each.
List<({Clue clue, Card card})> cluesAbout(SeatKnowledge seen, Card card) {
  Iterable<Card> cards(Iterable<int> bits) => bits.expand(bitsToCards);
  final turns = seen.opponentTurns.reversed;
  final holds = bitsToCards(seen.opponentHolds).toSet();
  final took = cards(seen.opponentTook.reversed).where(holds.contains);
  // A card it took back later says more than that it once threw or refused it.
  final threw = cards([for (final turn in turns) turn.thrown])
      .where((c) => !holds.contains(c))
      .toList();
  final refused = cards([
    for (final turn in turns) turn.refused,
    seen.opponentPassed,
  ]).where((c) => !holds.contains(c)).toList();

  bool sameRank(Card c) => c.rank == card.rank;
  bool near(Card c) => !sameRank(c) && _inSuit(c, card, 2);
  return {
    for (final c in took.where(sameRank)) ...[
      (clue: Clue.took, card: c),
      for (final t in threw.where((t) => _inSuit(t, c, 1)).take(1))
        (clue: Clue.threw, card: t),
    ],
    for (final c in took.where(near)) (clue: Clue.took, card: c),
    for (final test in [sameRank, near])
      for (final c in threw.where(test)) (clue: Clue.threw, card: c),
    for (final test in [sameRank, near])
      for (final c in refused.where(test)) (clue: Clue.refused, card: c),
  }.take(3).toList();
}

/// Whether [a] and [b] are of one suit and at most [ranks] ranks apart.
bool _inSuit(Card a, Card b, int ranks) =>
    a.suit == b.suit && (a.rank - b.rank).abs() <= ranks;
