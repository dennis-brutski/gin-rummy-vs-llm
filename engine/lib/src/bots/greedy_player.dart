import '../actions.dart';
import '../card.dart';
import '../melds.dart';
import '../player.dart';
import '../view.dart';

/// The spec's yardstick: takes a face-up card only if it strictly lowers its
/// best deadwood, discards to minimise deadwood (ties to the higher-points
/// card, then the higher rank), and ends the hand as soon as it legally can.
/// No opponent modelling; deterministic.
final class GreedyPlayer implements Player {
  GreedyPlayer();

  @override
  String get name => 'greedy';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      decideNow(view, legal);

  /// [decide], without waiting.
  Decision decideNow(PlayerView view, List<Action> legal) {
    if (legal.contains(const BigGin())) return const Decision(BigGin());
    final discards = legal.whereType<Discard>().map((d) => d.card).toList();
    if (discards.isNotEmpty) {
      return Decision(_discardAction(view, discards, legal));
    }
    return Decision(_drawAction(view, legal));
  }

  Action _drawAction(PlayerView view, List<Action> legal) {
    final decline = legal.firstWhere((a) => a is DrawStock || a is PassUpcard);
    for (final a in legal) {
      if (a case TakeUpcard(:final card) || TakeDiscard(:final card)) {
        final current = bestMelds(view.hand).deadwoodPoints;
        final after = [...view.hand, card];
        // The taken card may not be discarded this turn.
        final best = view.hand
            .map((c) => _deadwoodWithout(after, c))
            .reduce((x, y) => x < y ? x : y);
        return best < current ? a : decline;
      }
    }
    return decline;
  }

  Action _discardAction(
    PlayerView view,
    List<Card> discards,
    List<Action> legal,
  ) {
    Card? bestCard;
    var bestDeadwood = 0;
    for (final c in discards) {
      final d = _deadwoodWithout(view.hand, c);
      if (bestCard == null ||
          d < bestDeadwood ||
          (d == bestDeadwood && _higher(c, bestCard))) {
        bestCard = c;
        bestDeadwood = d;
      }
    }
    final card = bestCard!;
    if (legal.contains(Gin(card))) return Gin(card);
    if (legal.contains(Knock(card))) return Knock(card);
    return Discard(card);
  }

  static bool _higher(Card a, Card b) =>
      a.points > b.points || (a.points == b.points && a.rank > b.rank);

  static int _deadwoodWithout(List<Card> hand, Card card) => bestMelds([
    for (final c in hand)
      if (c != card) c,
  ]).deadwoodPoints;
}
