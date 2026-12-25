// Positions as `play_out` in `native/playout.rs` takes them.
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

/// The hand as the player who knows [seen] sees it, with [legal] its legal
/// moves: the `state` of `play_out`.
List<int> playoutState(SeatKnowledge seen, List<Action> legal) {
  final SeatKnowledge(:view, :shown) = seen;
  final last = view.history.lastOrNull?.action;
  return [
    view.seat,
    view.phase.index,
    // After two passes the player must draw from the stock.
    view.phase == Phase.draw && legal.length == 1 ? 1 : 0,
    seen.hand,
    view.stockCount,
    seen.pile,
    seen.top,
    ...shown.known,
    ...shown.threw,
    ...shown.refused,
    last is Discard ? cardToBit(last.card) : 0,
    seen.taken,
    seen.thrown,
    ...view.scores,
    view.history.where((m) => m.action is PassUpcard).length,
    view.discardPile.length,
    for (final card in view.discardPile) cardToBit(card),
  ];
}

/// The arguments of a `PlayOut`, and the position they come from.
typedef PlayoutPosition = ({
  SeatKnowledge seen,
  List<Action> legal,
  List<int> state,
  List<int> hands,
  List<int> stocks,
  List<int> moves,
});

/// The positions of the games from seed [firstSeed] on, without end, to check
/// playouts on: each with [deals] random deals and all its moves, also bad
/// ones, which lead to unusual hands. Careful makes three of four moves of the
/// games, chance the others.
Iterable<PlayoutPosition> playoutPositions({
  required int firstSeed,
  required int deals,
}) sync* {
  final careful = CarefulPlayer(readsOpponent: false);
  for (var seed = firstSeed; ; seed++) {
    final random = Random(seed);
    var s = newGame(seed);
    while (s.phase != Phase.gameOver) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      // The network counts big gin as gin.
      final legal = legalActions(s).where((a) => a is! BigGin).toList();
      final seen = SeatKnowledge.of(viewFor(s, s.turn));
      final hands = <int>[], stocks = <int>[];
      for (var n = 0; n < deals; n++) {
        final cards = [
          for (final card in bitsToCards(seen.unseen)) cardToBit(card),
        ]..shuffle(random);
        hands.add(
          cards.take(seen.missing).fold(seen.opponentHolds, (a, b) => a | b),
        );
        stocks.addAll(cards.skip(seen.missing));
      }
      yield (
        seen: seen,
        legal: legal,
        state: playoutState(seen, legal),
        hands: hands,
        stocks: stocks,
        moves: [for (final a in legal) netActionIndex(a)],
      );
      s = apply(
        s,
        random.nextInt(4) == 0
            ? legal[random.nextInt(legal.length)]
            : careful.actionFor(seen, legal),
      );
    }
  }
}
