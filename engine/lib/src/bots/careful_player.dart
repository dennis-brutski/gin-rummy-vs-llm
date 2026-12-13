import '../actions.dart';
import '../card.dart';
import '../careful_rules.dart';
import '../fast_hand.dart';
import '../known_cards.dart';
import '../player.dart';
import '../view.dart';
import 'greedy_player.dart';

/// A stronger opponent than Greedy: weighs a knock against the chance of gin,
/// keeps cards that can still meld and, if [readsOpponent], avoids throwing
/// what the opponent seems to collect. Draws as [GreedyPlayer]; deterministic.
///
/// For measuring only, never a source of training labels.
final class CarefulPlayer implements Player {
  CarefulPlayer({this.readsOpponent = true});

  final bool readsOpponent;
  final _greedy = GreedyPlayer();

  @override
  String get name => 'careful';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      decideNow(view, legal);

  /// [decide], without waiting.
  Decision decideNow(PlayerView view, List<Action> legal) {
    if (!legal.any((a) => a is Discard)) return _greedy.decideNow(view, legal);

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

  static Iterable<Card> _opponentThrew(PlayerView view) => [
    for (final (:seat, :action) in view.history)
      if (seat != view.seat)
        if (action case Discard(:final card)) card,
  ];
}
