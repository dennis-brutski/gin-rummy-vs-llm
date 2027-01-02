import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/move_facts.dart';
import 'package:test/test.dart';

List<Card> h(String s) => Card.parseAll(s);
Card c(String s) => Card.parse(s);

typedef Move = ({int seat, Action action});

const draw = (seat: 0, action: DrawStock());

PlayerView viewOf(
  String hand, {
  String pile = '',
  List<Move> history = const [draw],
  Phase phase = Phase.discard,
}) => PlayerView(
  seat: 0,
  hand: h(hand),
  discardPile: h(pile),
  stockCount: 30,
  history: history,
  scores: const [0, 0],
  phase: phase,
  handNo: 2,
  takenThisTurn: null,
);

/// Seat 1 took the upcard A♠ and threw the 9♠.
final List<Move> tookAce = [
  (seat: 1, action: TakeUpcard(c('A♠'))),
  (seat: 1, action: Discard(c('9♠'))),
];

/// The hand of the issue, after the K♦ came from the stock.
final kings = viewOf(
  '3♣ 5♦ 8♠ 9♣ 9♥ 10♦ 10♥ J♥ Q♥ K♦ K♠',
  pile: '9♠',
  history: [...tookAce, draw],
);

/// The same before the draw.
final beforeDraw = viewOf(
  '3♣ 5♦ 8♠ 9♣ 9♥ 10♦ 10♥ J♥ Q♥ K♠',
  pile: '9♠',
  history: tookAce,
  phase: Phase.draw,
);

/// Three runs and the 4♠.
const runs = 'A♣ 2♣ 3♣ 5♦ 6♦ 7♦ 9♥ 10♥ J♥ 4♠';

MoveFacts facts(PlayerView view, Action move) =>
    factsAfter(SeatKnowledge.of(view), move);

MoveFacts f(
  int deadwood,
  int useful,
  int danger, {
  int knock = 0,
  int gin = 0,
  required int next,
}) => (
  deadwood: deadwood,
  useful: useful,
  danger: danger,
  knock: knock,
  gin: gin,
  next: next,
);

void main() {
  test('deadwood, useful cards, danger and the next card after a discard', () {
    expect(facts(kings, Discard(c('K♠'))), f(45, 5, 2, next: 40));
    expect(facts(kings, Discard(c('8♠'))), f(47, 6, 4, next: 41));
    expect(facts(kings, Discard(c('K♦'))), f(45, 5, 2, next: 40));
  });

  test('a card the opponent holds is not useful, but counts for danger', () {
    final view = viewOf(
      '2♠ 3♠ A♥ 5♣ 7♦ 9♥ J♣ K♦ 4♦ 6♥ 8♣',
      pile: '9♠',
      history: [...tookAce, draw],
    );
    // The A♠ and the 4♠ would complete the run.
    expect(facts(view, Discard(c('K♦'))).useful, 1);
    // Three sets of aces, two with the A♠, and A♥ 2♥ 3♥.
    expect(facts(view, Discard(c('A♥'))), f(64, 1, 4, next: 61));
  });

  test('a knock has the facts of its discard', () {
    final view = viewOf('$runs K♠');
    expect(facts(view, Knock(c('K♠'))), f(4, 5, 4, knock: 41, gin: 5, next: 3));
    expect(facts(view, Discard(c('K♠'))), f(4, 5, 4, knock: 41, gin: 5, next: 3));
  });

  test('take: the facts after the best discard, never the taken card', () {
    // Throwing the K♠ leaves as much as the 10♦ does, but more useful cards.
    expect(facts(beforeDraw, TakeDiscard(c('9♠'))), f(26, 6, 4, next: 21));
    // Throwing the K♠ again would leave 4; the 4♠ is the best other card.
    final upcard = viewOf(
      runs,
      pile: 'K♠',
      history: const [],
      phase: Phase.upcard,
    );
    expect(facts(upcard, TakeUpcard(c('K♠'))), f(10, 5, 6, knock: 41, gin: 5, next: 6));
  });

  test('stock and pass: the hand as it is, danger 0', () {
    expect(facts(beforeDraw, const DrawStock()), f(45, 5, 0, next: 40));
    expect(facts(beforeDraw, const PassUpcard()), f(45, 5, 0, next: 40));
  });

  test('facts do not depend on what the player cannot see', () {
    GameState state({required bool swapped}) {
      final hidden = [
        for (final card in fullDeck())
          if (!kings.hand.contains(card) && card != c('9♠') && card != c('A♠'))
            card,
      ];
      final cards = swapped ? hidden.reversed.toList() : hidden;
      return GameState.debug(
        seed: 1,
        handNo: 2,
        dealer: 0,
        turn: 0,
        phase: Phase.discard,
        hands: [
          kings.hand,
          [c('A♠'), ...cards.take(9)],
        ],
        stock: cards.sublist(9),
        discardPile: kings.discardPile,
        scores: const [0, 0],
        handsWon: const [0, 0],
        history: kings.history,
        takenThisTurn: null,
        lastHand: null,
        finalScores: null,
      );
    }

    final a = state(swapped: false), b = state(swapped: true);
    expect(a.hands[1], isNot(b.hands[1]));
    for (final move in legalActions(a)) {
      expect(facts(viewFor(a, 0), move), facts(viewFor(b, 0), move));
    }
  });

  test('a draw is real only if the face-up card makes a meld; a discard only '
      'without gin', () {
    bool real(PlayerView view, List<Action> legal) =>
        isRealDecision(view, legal);
    const stock = DrawStock();
    expect(real(beforeDraw, [stock, TakeDiscard(c('9♠'))]), isTrue);
    // After two passes it may not be taken.
    expect(real(beforeDraw, [stock]), isFalse);
    final useless = viewOf(runs, pile: 'K♠', phase: Phase.draw);
    expect(real(useless, [stock, TakeDiscard(c('K♠'))]), isFalse);

    PlayerView upcard(String card) =>
        viewOf(runs, pile: card, history: const [], phase: Phase.upcard);
    const pass = PassUpcard();
    expect(real(upcard('8♦'), [TakeUpcard(c('8♦')), pass]), isTrue);
    expect(real(upcard('K♠'), [TakeUpcard(c('K♠')), pass]), isFalse);

    final throws = [Discard(c('4♠')), Discard(c('K♠'))];
    final discard = viewOf('$runs K♠');
    expect(real(discard, [...throws, Knock(c('K♠'))]), isTrue);
    expect(real(discard, [...throws, Gin(c('4♠'))]), isFalse);
    expect(real(discard, [const BigGin(), ...throws]), isFalse);
  });
}
