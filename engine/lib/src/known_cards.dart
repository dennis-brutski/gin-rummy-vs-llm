import 'actions.dart';
import 'card.dart';
import 'fast_hand.dart';
import 'view.dart';

/// The cards the opponent must hold: those it took from the discard pile (or
/// as the upcard) in this hand and has not discarded since.
Set<Card> knownOpponentCards(PlayerView view) {
  final known = <Card>{};
  for (final (:seat, :action) in view.history) {
    if (seat == view.seat) continue;
    switch (action) {
      case TakeUpcard(:final card) || TakeDiscard(:final card):
        known.add(card);
      case Discard(:final card) ||
          Knock(discard: final card) ||
          Gin(discard: final card):
        known.remove(card);
      case DrawStock() || PassUpcard() || BigGin():
        break;
    }
  }
  return known;
}

/// What the moves of a hand have shown, by seat, as bits (see
/// `fast_hand.dart`): the cards it must hold, all it has thrown, and those it
/// refused by drawing from the stock.
typedef ShownCards = ({List<int> known, List<int> threw, List<int> refused});

/// The [ShownCards] after [history], the moves of one hand.
ShownCards shownCards(List<({int seat, Action action})> history) {
  final known = [0, 0];
  final threw = [0, 0];
  final refused = [0, 0];
  // The card the previous move threw, so the one on offer.
  var offered = 0;
  for (final (:seat, :action) in history) {
    var thrown = 0;
    switch (action) {
      case TakeUpcard(:final card) || TakeDiscard(:final card):
        known[seat] |= cardsToBits([card]);
      case DrawStock():
        // After two passes nothing is on offer.
        refused[seat] |= offered;
      case Discard(:final card):
        thrown = cardsToBits([card]);
        known[seat] &= ~thrown;
        threw[seat] |= thrown;
      case PassUpcard() || Knock() || Gin() || BigGin():
        break;
    }
    offered = thrown;
  }
  return (known: known, threw: threw, refused: refused);
}
