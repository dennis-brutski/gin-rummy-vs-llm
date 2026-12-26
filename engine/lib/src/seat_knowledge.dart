import 'actions.dart';
import 'card.dart';
import 'fast_hand.dart';
import 'game.dart' as game;
import 'view.dart';

/// The cards the opponent must hold: those it took from the discard pile (or
/// as the upcard) in this hand and has not discarded since.
Set<Card> knownOpponentCards(PlayerView view) =>
    bitsToCards(SeatKnowledge.of(view).opponentHolds).toSet();

/// A card the opponent took from the discard pile (or as the upcard), and
/// whether it still holds it: false once it has discarded it again.
typedef TakenCard = ({Card card, bool held});

/// The cards the opponent took in this hand, each once, in the order it first
/// took them.
List<TakenCard> cardsOpponentTook(PlayerView view) {
  final seen = SeatKnowledge.of(view);
  return [
    for (final bit in seen.opponentTook)
      (card: bitsToCards(bit).single, held: seen.opponentHolds & bit != 0),
  ];
}

/// What the moves of a hand have shown, by seat, as bits (see
/// `fast_hand.dart`): the cards it must hold, all it has thrown, and those it
/// refused by drawing from the stock.
typedef ShownCards = ({List<int> known, List<int> threw, List<int> refused});

/// A finished turn of the opponent: the card it took or the one it refused by
/// drawing from the stock (0 if there was none), and the card it threw.
typedef OpponentTurn = ({int taken, int refused, int thrown});

/// Everything the player of a [view] can know about the hand, worked out once.
/// This is the only place that reads the cards out of the moves of a view. All
/// cards are bits (see `fast_hand.dart`). It never changes and can be sent to
/// an isolate.
final class SeatKnowledge {
  SeatKnowledge._({
    required this.view,
    required this.hand,
    required this.pile,
    required this.top,
    required this.taken,
    required this.shown,
    required this.opponentTook,
    required this.opponentTurns,
    required this.opponentPassed,
    required this.thrown,
    required this.turnsWithoutStockDraw,
  });

  factory SeatKnowledge.of(PlayerView view) {
    final known = [0, 0];
    final threw = [0, 0];
    final refused = [0, 0];
    final took = <int>[];
    final turns = <OpponentTurn>[];
    // What the opponent did before it throws.
    var turnTaken = 0;
    var turnRefused = 0;
    // The card the previous move threw, so the one on offer.
    var offered = 0;
    var thrown = 0;
    var upcardTaken = 0;
    var passed = false;
    for (final (:seat, :action) in view.history) {
      final isOpponent = seat != view.seat;
      var thrownNow = 0;
      switch (action) {
        case TakeUpcard(:final card) || TakeDiscard(:final card):
          final bit = cardsToBits([card]);
          known[seat] |= bit;
          if (action is TakeUpcard) upcardTaken = bit;
          if (isOpponent) {
            (turnTaken, turnRefused) = (bit, 0);
            if (!took.contains(bit)) took.add(bit);
          }
        case DrawStock():
          // After two passes nothing is on offer.
          refused[seat] |= offered;
          if (isOpponent) (turnTaken, turnRefused) = (0, offered);
        case Discard(:final card):
          thrownNow = cardsToBits([card]);
          known[seat] &= ~thrownNow;
          threw[seat] |= thrownNow;
          thrown++;
          if (isOpponent) {
            turns.add((
              taken: turnTaken,
              refused: turnRefused,
              thrown: thrownNow,
            ));
          }
        case Knock(discard: final card) || Gin(discard: final card):
          known[seat] &= ~cardsToBits([card]);
        case PassUpcard():
          if (isOpponent) passed = true;
        case BigGin():
          break;
      }
      offered = thrownNow;
    }

    final pile = view.discardPile;
    int upcard() {
      if (upcardTaken != 0) return upcardTaken;
      // Until it is taken it lies at the bottom of the pile.
      return pile.isEmpty ? 0 : cardsToBits([pile.first]);
    }

    return SeatKnowledge._(
      view: view,
      hand: cardsToBits(view.hand),
      pile: cardsToBits(pile),
      top: pile.isEmpty ? 0 : cardsToBits([pile.last]),
      taken: switch (view.takenThisTurn) {
        final card? => cardsToBits([card]),
        null => 0,
      },
      shown: (
        known: List.unmodifiable(known),
        threw: List.unmodifiable(threw),
        refused: List.unmodifiable(refused),
      ),
      opponentTook: List.unmodifiable(took),
      opponentTurns: List.unmodifiable(turns),
      opponentPassed: passed ? upcard() : 0,
      thrown: thrown,
      turnsWithoutStockDraw: game.turnsWithoutStockDraw(view.history),
    );
  }

  /// The view all this comes from.
  final PlayerView view;

  /// The player's own cards.
  final int hand;

  /// All cards of the discard pile.
  final int pile;

  /// The top card of the discard pile; 0 if it is empty.
  final int top;

  /// The card taken this turn, which may not be thrown; 0 if there is none.
  final int taken;

  /// What the moves have shown of both seats.
  final ShownCards shown;

  /// The cards the opponent took from the discard pile or as the upcard, each
  /// once, in the order it first took them; also those it has thrown since.
  final List<int> opponentTook;

  /// The turns the opponent has finished in this hand, oldest first.
  final List<OpponentTurn> opponentTurns;

  /// The upcard if the opponent passed it, else 0.
  final int opponentPassed;

  /// How many cards both seats have thrown, not counting one that ended the
  /// hand.
  final int thrown;

  /// The turns since the last stock draw, as the rules count them.
  final int turnsWithoutStockDraw;

  int get _opponent => 1 - view.seat;

  /// The cards the opponent must hold.
  int get opponentHolds => shown.known[_opponent];

  /// All cards the opponent has thrown.
  int get opponentThrew => shown.threw[_opponent];

  /// The cards the opponent refused by drawing from the stock.
  int get opponentRefused => shown.refused[_opponent];

  /// The cards in the stock or among those of the opponent that aren't known.
  late final int unseen =
      cardsToBits(fullDeck()) & ~(hand | pile | opponentHolds);

  /// How many of the opponent's 10 cards aren't known.
  late final int missing = 10 - bitsToCards(opponentHolds).length;

  /// Throws a [StateError] unless the [unseen] cards are as many as the
  /// opponent's [missing] ones and the stock: only then can they be dealt.
  void checkUnseen() {
    final count = bitsToCards(unseen).length;
    final expected = missing + view.stockCount;
    if (count != expected) {
      throw StateError('$count unseen cards in the view, not $expected');
    }
  }
}
