import 'actions.dart';
import 'card.dart';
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
