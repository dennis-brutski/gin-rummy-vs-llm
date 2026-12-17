import '../actions.dart';
import '../card.dart';
import '../careful_rules.dart';
import '../fast_hand.dart';
import '../known_cards.dart';
import '../player.dart';
import '../view.dart';

/// A stronger opponent than Greedy: takes a face-up card only if it joins a
/// meld and lowers the deadwood, weighs a knock against the chance of gin,
/// keeps cards that can still meld and, if [readsOpponent], avoids throwing
/// what the opponent seems to collect. Deterministic.
///
/// For measuring only, never a source of training labels.
final class CarefulPlayer implements Player {
  CarefulPlayer({this.readsOpponent = true});

  final bool readsOpponent;

  @override
  String get name => 'careful';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      decideNow(view, legal);

  /// [decide], without waiting.
  Decision decideNow(PlayerView view, List<Action> legal) {
    if (!legal.any((a) => a is Discard)) {
      return Decision(_drawAction(view, legal));
    }

    final taken = view.takenThisTurn;
    final choice = carefulThrow(
      hand: cardsToBits(view.hand),
      pile: cardsToBits(view.discardPile),
      thrown: view.history.where((m) => m.action is Discard).length,
      taken: taken == null ? 0 : cardsToBits([taken]),
      opponentHas: readsOpponent ? cardsToBits(knownOpponentCards(view)) : 0,
      opponentThrew: readsOpponent ? cardsToBits(_opponentThrew(view)) : 0,
    );
    if (choice.move == CarefulMove.bigGin) return const Decision(BigGin());
    final card = bitsToCards(choice.card).single;
    return Decision(switch (choice.move) {
      CarefulMove.gin => Gin(card),
      CarefulMove.knock => Knock(card),
      _ => Discard(card),
    });
  }

  static Action _drawAction(PlayerView view, List<Action> legal) {
    for (final a in legal) {
      if (a case TakeUpcard(:final card) || TakeDiscard(:final card)
          when carefulTakes(cardsToBits(view.hand), cardsToBits([card]))) {
        return a;
      }
    }
    return legal.firstWhere((a) => a is DrawStock || a is PassUpcard);
  }

  static Iterable<Card> _opponentThrew(PlayerView view) => [
    for (final (:seat, :action) in view.history)
      if (seat != view.seat)
        if (action case Discard(:final card)) card,
  ];
}
