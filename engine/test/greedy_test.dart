import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

List<Card> h(String s) => Card.parseAll(s);

/// Seat 0 holds [hand]; [top] (if given) is the only card on the discard
/// pile; seat 1 gets ten other cards and the rest form the stock.
GameState position(List<Card> hand, {Card? top, required Phase phase}) {
  final rest = [
    for (final c in fullDeck())
      if (!hand.contains(c) && c != top) c,
  ];
  return GameState.debug(
    seed: 1,
    handNo: 1,
    dealer: 1,
    turn: 0,
    phase: phase,
    hands: [hand, rest.sublist(0, 10)],
    stock: rest.sublist(10),
    discardPile: [?top],
    scores: const [0, 0],
    handsWon: const [0, 0],
    history: const [],
    takenThisTurn: null,
    lastHand: null,
    finalScores: null,
  );
}

Future<Action> greedyAction(GameState s) async =>
    (await GreedyPlayer().decide(viewFor(s, 0), legalActions(s))).action;

void main() {
  test('takes a discard that completes a run', () async {
    final s = position(
      h('7♠ 8♠ K♥ K♦ 2♣ 3♦ 5♥ 9♣ J♦ Q♣'),
      top: Card.parse('9♠'),
      phase: Phase.draw,
    );
    expect(await greedyAction(s), TakeDiscard(Card.parse('9♠')));
  });

  test('draws from stock when the discard is useless', () async {
    final s = position(
      h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ 2♥ K♦'),
      top: Card.parse('Q♥'),
      phase: Phase.draw,
    );
    expect(await greedyAction(s), const DrawStock());
  });

  test('knocks with the best discard', () async {
    final s = position(
      h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥ K♦'),
      phase: Phase.discard,
    );
    expect(await greedyAction(s), Knock(Card.parse('K♦')));
  });

  test('takes gin over knock', () async {
    final s = position(
      h('A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 10♦ J♦ Q♦ 8♣'),
      phase: Phase.discard,
    );
    expect(await greedyAction(s), Gin(Card.parse('8♣')));
  });

  test('discards the highest loose card', () async {
    final s = position(
      h('4♠ 5♠ 4♥ 9♦ 9♣ Q♣ K♠ 7♥ 2♣ 3♦ J♦'),
      phase: Phase.discard,
    );
    expect(await greedyAction(s), Discard(Card.parse('K♠')));
  });

  test('beats random in at least 95 of 100 games', () async {
    var wins = 0;
    for (var seed = 0; seed < 100; seed++) {
      final r = await playGame(
        seed.isEven
            ? [GreedyPlayer(), RandomPlayer(seed)]
            : [RandomPlayer(seed), GreedyPlayer()],
        seed,
      );
      if (r.winner == (seed.isEven ? 0 : 1)) wins++;
    }
    expect(wins, greaterThanOrEqualTo(95));
  });
}
