import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/opponent_clues.dart';
import 'package:test/test.dart';

Card c(String s) => Card.parse(s);

/// What seat 0 can tell about [card] after the opponent, seat 1, passed
/// [passed], and in each of [turns] took the card before or drew (null), then
/// threw another. Seat 0 throws the cards it is offered.
List<String> clues(
  String card,
  List<({String offered, bool takes, String throws})> turns, {
  String? passed,
}) {
  final history = <({int seat, Action action})>[
    if (passed != null) (seat: 1, action: const PassUpcard()),
    if (passed != null) (seat: 0, action: TakeUpcard(c(passed))),
    for (final (i, (:offered, :takes, :throws)) in turns.indexed) ...[
      if (i > 0 || passed == null) (seat: 0, action: const DrawStock()),
      (seat: 0, action: Discard(c(offered))),
      (seat: 1, action: takes ? TakeDiscard(c(offered)) : const DrawStock()),
      (seat: 1, action: Discard(c(throws))),
    ],
  ];
  final view = viewFor(
    GameState.debug(
      seed: 1,
      handNo: 1,
      dealer: 0,
      turn: 0,
      phase: Phase.draw,
      hands: [
        [c(card)],
        const [],
      ],
      stock: const [],
      discardPile: [c(turns.last.throws)],
      scores: const [0, 0],
      handsWon: const [0, 0],
      history: history,
      takenThisTurn: null,
      lastHand: null,
      finalScores: null,
    ),
    0,
  );
  return [
    for (final (:clue, :card) in cluesAbout(SeatKnowledge.of(view), c(card)))
      '${clue.name} $card',
  ];
}

void main() {
  test('took Q♥ and threw J♥: it collects queens', () {
    final turns = [
      (offered: 'Q♥', takes: true, throws: 'J♥'),
      (offered: '2♣', takes: false, throws: '5♦'),
    ];
    expect(clues('Q♠', turns), ['took Q♥', 'threw J♥']);
    expect(clues('9♠', turns), isEmpty);
    // The queen needs the jack for every run, but 10♥ only hears of the cards.
    expect(clues('10♥', turns), ['took Q♥', 'threw J♥']);
  });

  test('threw a king: it hardly collects kings', () {
    expect(clues('K♠', [(offered: '2♣', takes: false, throws: 'K♦')]), [
      'threw K♦',
    ]);
  });

  test(
    'a passed face-up card and refused cards count, also the card itself',
    () {
      final turns = [(offered: '8♦', takes: false, throws: '2♣')];
      expect(clues('7♠', turns, passed: '7♠'), ['refused 7♠']);
      expect(clues('8♠', turns, passed: '7♠'), ['refused 8♦', 'refused 7♠']);
    },
  );

  test('a card it took and threw again only counts as thrown', () {
    final turns = [
      (offered: 'Q♥', takes: true, throws: '2♣'),
      (offered: '3♣', takes: false, throws: 'Q♥'),
    ];
    expect(clues('Q♠', turns), ['threw Q♥']);
  });

  test(
    'at most three, the same rank before the same suit, the latest first',
    () {
      final turns = [
        (offered: '9♣', takes: false, throws: '9♦'),
        (offered: '8♠', takes: true, throws: '9♥'),
        (offered: '2♣', takes: false, throws: '10♠'),
      ];
      expect(clues('9♠', turns), ['took 8♠', 'threw 9♥', 'threw 9♦']);
    },
  );
}
