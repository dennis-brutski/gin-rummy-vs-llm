import 'card.dart';

// A set of cards as the 52 low bits of an int: bit `suit.index * 13 + rank - 1`.

/// [card] as its bit.
int cardToBit(Card card) => 1 << (card.suit.index * 13 + card.rank - 1);

/// [cards] as bits.
int cardsToBits(Iterable<Card> cards) =>
    cards.fold(0, (bits, c) => bits | cardToBit(c));

/// The cards in [bits], in deck order.
List<Card> bitsToCards(int bits) => [
  for (var rest = bits; rest != 0; rest &= rest - 1) _deck[_lowestIndex(rest)],
];

/// The lowest deadwood points of [hand]: what `bestMelds` finds, faster.
int deadwoodOf(int hand) {
  final melds = [
    for (final meld in _melds)
      if (hand & meld.bits == meld.bits) meld,
  ];
  return _pointsOf(hand) - _mostMelded(hand, melds, 0);
}

/// The cards not in [hand] that would make a new meld with cards of [hand] or
/// extend one it has.
int completingCards(int hand) {
  // Each result bit is a card whose two partners, at the given distances
  // above (>>) or below (<<) it, are both in the hand.
  final lowEnd = hand >> 1 & hand >> 2 & _ranks(1, 11);
  final middle = hand >> 1 & hand << 1 & _ranks(2, 12);
  final highEnd = hand << 1 & hand << 2 & _ranks(3, 13);

  var once = 0;
  var twice = 0;
  for (var suit = 0; suit < 4; suit++) {
    final ranks = hand >> (suit * 13) & _oneSuit;
    twice |= once & ranks;
    once |= ranks;
  }
  final sets = twice * _everySuit;

  return (lowEnd | middle | highEnd | sets) & ~hand;
}

/// Whether [hand] has less deadwood once [card] is added and another card
/// thrown, which may not be one of [keep].
bool lowersDeadwood(int hand, int card, {int keep = 0}) {
  var throws = hand & ~keep;
  if (completingCards(hand) & card == 0) {
    // The card joins no meld, so only throwing one with more points helps.
    throws &= _cardsAbove[_points[_lowestIndex(card)]];
    if (throws == 0) return false;
  }
  final current = deadwoodOf(hand);
  final added = hand | card;
  for (var rest = throws; rest != 0; rest &= rest - 1) {
    if (deadwoodOf(added & ~(rest & -rest)) < current) return true;
  }
  return false;
}

typedef _Meld = ({int bits, int points});

const _oneSuit = (1 << 13) - 1;

/// Times a one-suit pattern: that pattern in all four suits.
const _everySuit = 1 | 1 << 13 | 1 << 26 | 1 << 39;

/// The ranks [from] to [to] in all four suits.
int _ranks(int from, int to) => ((1 << to) - (1 << (from - 1))) * _everySuit;

final List<Card> _deck = fullDeck();

/// Every set, and every run of 3 to 5 cards; longer runs are made of these.
final List<_Meld> _melds = [
  for (var rank = 1; rank <= 13; rank++) ...[
    _meld(_ranks(rank, rank)),
    for (var suit = 0; suit < 4; suit++)
      _meld(_ranks(rank, rank) & ~(_oneSuit << (suit * 13))),
  ],
  for (var suit = 0; suit < 4; suit++)
    for (var length = 3; length <= 5; length++)
      for (var low = 1; low + length <= 14; low++)
        _meld(_ranks(low, low + length - 1) & _oneSuit << (suit * 13)),
];

_Meld _meld(int bits) => (bits: bits, points: _pointsOf(bits));

int _lowestIndex(int bits) => (bits & -bits).bitLength - 1;

int _pointsOf(int bits) {
  var points = 0;
  for (var rest = bits; rest != 0; rest &= rest - 1) {
    points += _points[_lowestIndex(rest)];
  }
  return points;
}

final List<int> _points = [for (final c in _deck) c.points];

/// By points: the cards with more than that.
final List<int> _cardsAbove = [
  for (var points = 0; points <= 10; points++)
    cardsToBits(_deck.where((c) => c.points > points)),
];

/// The most points that disjoint [melds], from index [from] on, take out of
/// [hand].
int _mostMelded(int hand, List<_Meld> melds, int from) {
  var most = 0;
  for (var i = from; i < melds.length; i++) {
    final meld = melds[i];
    if (hand & meld.bits != meld.bits) continue;
    final points = meld.points + _mostMelded(hand & ~meld.bits, melds, i + 1);
    if (points > most) most = points;
  }
  return most;
}
