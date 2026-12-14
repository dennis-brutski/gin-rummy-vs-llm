import 'card.dart';
import 'melds.dart' show sortCards;

/// A move. [id] is a fixed string used in LLM prompts and logs; actions are
/// equal when their ids are.
sealed class Action {
  const Action();

  String get id;

  @override
  bool operator ==(Object other) => other is Action && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => id;
}

/// Take the top card of the stock.
final class DrawStock extends Action {
  const DrawStock();

  @override
  String get id => 'draw stock';
}

/// Take the top card of the discard pile.
final class TakeDiscard extends Action {
  const TakeDiscard(this.card);

  final Card card;

  @override
  String get id => 'take discard $card';
}

/// First turn: take the upcard.
final class TakeUpcard extends Action {
  const TakeUpcard(this.card);

  final Card card;

  @override
  String get id => 'take upcard $card';
}

/// First turn: decline the upcard.
final class PassUpcard extends Action {
  const PassUpcard();

  @override
  String get id => 'pass';
}

/// Discard a card and end the turn.
final class Discard extends Action {
  const Discard(this.card);

  final Card card;

  @override
  String get id => 'discard $card';
}

/// Discard a card and knock (deadwood ≤ 10 after the discard).
///
/// Without [melds] the knocker lays down the lowest-deadwood grouping; with
/// them, exactly those melds (see `isLegal`).
final class Knock extends Action {
  const Knock(this.discard, {this.melds});

  final Card discard;

  /// The melds the knocker chose to lay down; null for the lowest-deadwood
  /// grouping.
  final List<List<Card>>? melds;

  @override
  String get id {
    final melds = this.melds;
    if (melds == null) return 'knock, discarding $discard';
    final sorted = [for (final m in melds) sortCards(m)]
      ..sort((a, b) {
        if (a.isEmpty || b.isEmpty) return a.length.compareTo(b.length);
        final (x, y) = (a.first, b.first);
        return x.rank != y.rank
            ? x.rank.compareTo(y.rank)
            : x.suit.index.compareTo(y.suit.index);
      });
    return 'knock, discarding $discard, melding '
        '${sorted.map((m) => m.join(' ')).join(' / ')}';
  }
}

/// Discard a card and go gin (0 deadwood after the discard).
final class Gin extends Action {
  const Gin(this.discard);

  final Card discard;

  @override
  String get id => 'gin, discarding $discard';
}

/// All 11 cards melded after the draw.
final class BigGin extends Action {
  const BigGin();

  @override
  String get id => 'big gin';
}

/// The action whose [Action.id] is [id].
///
/// Throws a [FormatException] for an unknown id.
Action actionFromId(String id) {
  const plain = {
    'draw stock': DrawStock(),
    'pass': PassUpcard(),
    'big gin': BigGin(),
  };
  if (plain[id] case final action?) return action;
  if (_knockWithMelds(id) case final action?) return action;
  for (final (prefix, make) in <(String, Action Function(Card))>[
    ('take discard ', TakeDiscard.new),
    ('take upcard ', TakeUpcard.new),
    ('discard ', Discard.new),
    ('knock, discarding ', Knock.new),
    ('gin, discarding ', Gin.new),
  ]) {
    if (!id.startsWith(prefix)) continue;
    try {
      final action = make(Card.parse(id.substring(prefix.length)));
      if (action.id == id) return action;
    } on FormatException {
      // Not a card: not an id.
    }
    break;
  }
  throw FormatException('Not an action id', id);
}

/// The [Knock] with melds whose id is [id]; null when [id] is not one.
Knock? _knockWithMelds(String id) {
  const prefix = 'knock, discarding ';
  const melding = ', melding ';
  final at = id.indexOf(melding);
  if (!id.startsWith(prefix) || at < 0) return null;
  try {
    final discard = Card.parse(id.substring(prefix.length, at));
    final text = id.substring(at + melding.length);
    if (text.isEmpty) return null;
    final melds = [
      for (final meld in text.split(' / '))
        [for (final card in meld.split(' ')) Card.parse(card)],
    ];
    final knock = Knock(discard, melds: melds);
    return knock.id == id ? knock : null;
  } on FormatException {
    return null;
  }
}
