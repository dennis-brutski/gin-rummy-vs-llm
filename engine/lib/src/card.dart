/// The four suits, in deck order.
enum Suit {
  clubs('♣'),
  diamonds('♦'),
  hearts('♥'),
  spades('♠');

  const Suit(this.symbol);

  /// The suit symbol used in card text: `♣ ♦ ♥ ♠`.
  final String symbol;
}

const _rankNames = [
  'A', '2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', //
];

/// A playing card. Rank 1 is the ace (low), 11–13 are J, Q, K.
final class Card {
  const Card(this.rank, this.suit)
    : assert(rank >= 1 && rank <= 13, 'rank must be 1–13');

  final int rank;
  final Suit suit;

  /// Deadwood value: ace 1, 2–10 pip value, J/Q/K 10.
  int get points => rank > 10 ? 10 : rank;

  /// Parses card text such as `A♠`, `10♦` or `K♥`.
  ///
  /// Throws a [FormatException] for anything else.
  static Card parse(String text) {
    final t = text.trim();
    for (final suit in Suit.values) {
      if (!t.endsWith(suit.symbol)) continue;
      final rank = _rankNames.indexOf(
        t.substring(0, t.length - suit.symbol.length),
      );
      if (rank >= 0) return Card(rank + 1, suit);
    }
    throw FormatException('Not a card', text);
  }

  /// Parses space-separated card text such as `7♠ 8♠ 9♠`.
  static List<Card> parseAll(String spaceSeparated) => [
    for (final part in spaceSeparated.trim().split(RegExp(r'\s+')))
      if (part.isNotEmpty) parse(part),
  ];

  @override
  bool operator ==(Object other) =>
      other is Card && other.rank == rank && other.suit == suit;

  @override
  int get hashCode => Object.hash(rank, suit);

  @override
  String toString() => '${_rankNames[rank - 1]}${suit.symbol}';
}

/// All 52 cards: suits in [Suit] order, ranks ascending within each suit.
List<Card> fullDeck() => [
  for (final suit in Suit.values)
    for (var rank = 1; rank <= 13; rank++) Card(rank, suit),
];
