import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_engine/gin_engine.dart';

/// A game position as a seed and the ids of the actions played from its deal,
/// as a saved game keeps it. `positions_test.dart` checks that each position
/// below is still what it says.
/// The actions are as [SavedGame.actions].
class Position {
  /// [actions] are action ids separated by `; `.
  Position(this.seed, String actions) : actions = actions.split('; ');

  Position._(this.seed, this.actions);

  final int seed;
  final List<String> actions;

  /// The state the actions lead to; throws when they no longer replay.
  GameState get state =>
      replayActions(seed, actions) ??
      (throw StateError('the position on seed $seed no longer replays'));

  /// The first [n] actions only.
  Position take(int n) => Position._(seed, actions.sublist(0, n));

  /// All but the last [n] actions.
  Position back(int n) => take(actions.length - n);
}

/// Seat 0 is to discard and may knock with some cards but not others, the
/// first of them with one way to meld, and cannot go gin.
final knockPosition = Position(326, 'pass; pass; draw stock');

/// Seat 0 is to discard and may knock with one card in more than one way, the
/// second with other deadwood than the first ([choiceKnock]), and cannot go
/// gin. Seat 1 played as Greedy does.
final knockChoicePosition = Position(
  1385,
  'pass; pass; draw stock; discard K♠; draw stock; discard K♦; '
  'draw stock; discard 9♥; take discard 9♥; discard J♠; draw stock',
);

/// As [knockChoicePosition], but seat 1 played as the Level 1 bot does.
final level1KnockChoicePosition = Position(
  619,
  'pass; take upcard K♥; discard 9♦; draw stock; discard Q♥; '
  'draw stock; discard Q♦; draw stock; discard 10♥; draw stock; '
  'discard 10♦; draw stock; discard 8♦; take discard 8♦; discard 10♣; '
  'draw stock',
);

/// Seat 0 is to discard and may go gin, not big gin, with a card it did not
/// take this turn; not with every card.
final ginPosition = Position(
  326,
  'pass; pass; draw stock; discard K♦; draw stock; discard J♠; draw stock',
);

/// A seed whose first hand for seat 0 has two ways to group it, the second
/// with more deadwood.
const twoWaysSeed = 108;

/// A first hand that ended with a knock, without an undercut.
final knockedHand = Position(100, 'pass; take upcard J♣; knock, discarding 9♦');

/// A first hand that ended with an undercut, not a tie.
final undercutHand = Position(
  47,
  'pass; pass; draw stock; discard K♠; draw stock; discard Q♥; '
  'draw stock; discard 10♦; take discard 10♦; discard 9♠; '
  'take discard 9♠; discard 8♥; take discard 8♥; discard 9♣; '
  'draw stock; discard 7♣; take discard 7♣; discard 8♥; '
  'draw stock; discard 7♦; take discard 7♦; discard 6♠; '
  'take discard 6♠; knock, discarding 4♣',
);

/// A first hand that ended with gin.
final ginHand = Position(
  299,
  'take upcard 6♣; discard K♠; draw stock; discard K♣; '
  'draw stock; discard K♦; draw stock; discard J♠; '
  'take discard J♠; discard 10♥; take discard 10♥; discard 10♣; '
  'draw stock; discard 9♠; draw stock; gin, discarding 4♥',
);

/// A whole game of Greedy against itself, in which each seat wins a hand.
final greedyGame = Position(
  49,
  // Hand 1, [greedyFirstHand].
  'take upcard 4♥; discard K♣; draw stock; discard J♦; '
  'draw stock; discard Q♥; draw stock; discard 9♠; '
  'take discard 9♠; discard Q♣; draw stock; discard 10♥; '
  'draw stock; discard 9♦; draw stock; discard J♣; '
  'draw stock; knock, discarding 6♠; '
  // Hand 2.
  'take upcard 4♣; discard K♦; draw stock; discard K♥; '
  'draw stock; discard 10♣; draw stock; discard 7♥; '
  'take discard 7♥; discard 10♥; draw stock; knock, discarding 6♣; '
  // Hand 3.
  'pass; pass; draw stock; discard K♦; take discard K♦; discard Q♥; '
  'draw stock; discard 8♥; take discard 8♥; knock, discarding 4♣; '
  // Hand 4.
  'take upcard 3♣; discard K♦; draw stock; discard K♥; '
  'draw stock; discard J♠; draw stock; discard K♠; '
  'draw stock; discard 8♦; take discard 8♦; discard 10♣; '
  'draw stock; discard 5♦; take discard 5♦; discard 9♣; '
  'draw stock; discard K♣; draw stock; discard 8♦; '
  'draw stock; discard J♥; take discard J♥; discard 7♣; '
  'draw stock; discard 5♣; take discard 5♣; gin, discarding 7♦',
);

/// The first hand of [greedyGame]. Its last two turns drew from the stock.
final greedyFirstHand = greedyGame.take(18);

/// The ways to knock when seat 0 discards [discard] in [s]: the groupings of
/// the other cards with 10 points or less.
List<MeldResult> knockWays(GameState s, Card discard) => [
  for (final w in meldChoices([
    for (final c in s.hands[0])
      if (c != discard) c,
  ]))
    if (w.deadwoodPoints <= 10) w,
];

/// The first knock in [s] with more than one way, the second with other
/// deadwood than the first.
Knock choiceKnock(GameState s) => legalActions(s).whereType<Knock>().firstWhere(
  (k) {
    final ways = knockWays(s, k.discard);
    return ways.length > 1 && ways[1].deadwoodPoints != ways[0].deadwoodPoints;
  },
);
