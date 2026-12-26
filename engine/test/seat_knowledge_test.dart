import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:test/test.dart';

List<Card> h(String s) => Card.parseAll(s);
Card c(String s) => Card.parse(s);
int bits(String cards) => cardsToBits(h(cards));

typedef Move = ({int seat, Action action});

Move me(Action a) => (seat: 0, action: a);
Move opponent(Action a) => (seat: 1, action: a);

PlayerView viewWith(List<Move> history, {String pile = ''}) => PlayerView(
  seat: 0,
  hand: h('A♠'),
  discardPile: h(pile),
  stockCount: 20,
  history: history,
  scores: const [0, 0],
  phase: Phase.draw,
  handNo: 1,
  takenThisTurn: null,
);

OpponentTurn turn({String taken = '', String refused = '', String? threw}) =>
    (taken: bits(taken), refused: bits(refused), thrown: bits(threw ?? ''));

/// The opponent took the upcard Q♥ and threw [thrown]; seat 0 has drawn.
List<Move> tookQueenAndThrew(String thrown) => [
  me(const PassUpcard()),
  opponent(TakeUpcard(c('Q♥'))),
  opponent(Discard(c(thrown))),
  me(const DrawStock()),
];

/// Seat 1 passed the upcard J♦ and seat 0 took it; since then seat 1 has taken
/// the 6♥ and refused the 2♦, and seat 0 has taken the J♣.
final midHand = PlayerView(
  seat: 0,
  hand: h('A♠ 2♠ 3♠ 7♥ 7♦ 9♣ K♥ 4♦ 5♣ J♦ J♣'),
  discardPile: h('7♣ 2♦'),
  stockCount: 29,
  history: [
    opponent(const PassUpcard()),
    me(TakeUpcard(c('J♦'))),
    me(Discard(c('6♥'))),
    opponent(TakeDiscard(c('6♥'))),
    opponent(Discard(c('7♣'))),
    me(const DrawStock()),
    me(Discard(c('2♦'))),
    opponent(const DrawStock()),
    opponent(Discard(c('J♣'))),
    me(TakeDiscard(c('J♣'))),
  ],
  scores: const [20, 45],
  phase: Phase.discard,
  handNo: 1,
  takenThisTurn: c('J♣'),
);

void main() {
  test('the cards on the table and in the own hand', () {
    final seen = SeatKnowledge.of(midHand);
    expect(seen.hand, bits('A♠ 2♠ 3♠ 7♥ 7♦ 9♣ K♥ 4♦ 5♣ J♦ J♣'));
    expect(seen.pile, bits('7♣ 2♦'));
    expect(seen.top, bits('2♦'));
    expect(seen.taken, bits('J♣'));
    final nothing = SeatKnowledge.of(viewWith(const []));
    expect((nothing.pile, nothing.top, nothing.taken), (0, 0, 0));
  });

  test('what each seat holds, threw and refused', () {
    final seen = SeatKnowledge.of(midHand);
    expect(seen.shown.known, [bits('J♦ J♣'), bits('6♥')]);
    expect(seen.shown.threw, [bits('6♥ 2♦'), bits('7♣ J♣')]);
    // The 7♣ and the 2♦, on offer when they drew from the stock.
    expect(seen.shown.refused, [bits('7♣'), bits('2♦')]);
    expect(seen.opponentHolds, bits('6♥'));
    expect(seen.opponentThrew, bits('7♣ J♣'));
    expect(seen.opponentRefused, bits('2♦'));
    expect(seen.missing, 9);
  });

  test('how many cards were thrown, and turns without a stock draw', () {
    final seen = SeatKnowledge.of(midHand);
    expect(seen.thrown, 4);
    expect(seen.turnsWithoutStockDraw, 1);
  });

  test('a card thrown to end the hand is no longer held, nor counted', () {
    for (final end in <Action>[Knock(c('6♥')), Gin(c('6♥'))]) {
      final seen = SeatKnowledge.of(
        viewWith([opponent(TakeDiscard(c('6♥'))), opponent(end)]),
      );
      expect(seen.opponentHolds, 0);
      expect(seen.opponentThrew, 0);
      expect(seen.thrown, 0);
    }
  });

  group('the upcard the opponent passed', () {
    int passed(List<Move> history, {String pile = ''}) =>
        SeatKnowledge.of(viewWith(history, pile: pile)).opponentPassed;

    test('is the bottom of the pile, or the card taken since', () {
      expect(passed([opponent(const PassUpcard())], pile: 'J♦ 8♣'), bits('J♦'));
      expect(SeatKnowledge.of(midHand).opponentPassed, bits('J♦'));
    });

    test('is none if only the player passed', () {
      expect(passed([me(const PassUpcard())], pile: 'J♦'), 0);
      expect(passed(const [], pile: 'J♦'), 0);
    });
  });

  group('the unseen cards', () {
    test('are neither in the own hand, in the pile nor known', () {
      final seen = SeatKnowledge.of(midHand);
      expect(
        bitsToCards(seen.unseen).toSet(),
        fullDeck().toSet().difference({
          ...midHand.hand,
          ...midHand.discardPile,
          c('6♥'),
        }),
      );
    });

    test('must fill the opponent\'s hand and the stock', () {
      expect(SeatKnowledge.of(midHand).checkUnseen, returnsNormally);
      // Made without the check; it fails only where it is asked for.
      final wrong = SeatKnowledge.of(viewWith(const []));
      expect(
        wrong.checkUnseen,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            '51 unseen cards in the view, not 30',
          ),
        ),
      );
    });
  });

  test('can be sent to an isolate', () async {
    final seen = SeatKnowledge.of(midHand);
    final back = await Isolate.run(() => seen);
    expect(back.unseen, seen.unseen);
    expect(back.shown.refused, seen.shown.refused);
    expect(back.opponentTurns, seen.opponentTurns);
    expect(back.view.hand, midHand.hand);
  });

  group('knownOpponentCards', () {
    Set<Card> known(List<Move> history) =>
        knownOpponentCards(viewWith(history));

    test('the upcard the opponent took', () {
      expect(known(tookQueenAndThrew('J♥')), {c('Q♥')});
    });

    test('a card taken from the discard pile', () {
      expect(
        known([
          me(Discard(c('7♦'))),
          opponent(TakeDiscard(c('7♦'))),
          opponent(Discard(c('K♠'))),
        ]),
        {c('7♦')},
      );
    });

    test('not a card discarded again', () {
      expect(
        known([
          opponent(TakeDiscard(c('7♦'))),
          opponent(Discard(c('K♠'))),
          me(const DrawStock()),
          me(Discard(c('2♠'))),
          opponent(const DrawStock()),
          opponent(Discard(c('7♦'))),
        ]),
        isEmpty,
      );
    });

    test("not the player's own takes", () {
      expect(
        known([
          me(TakeUpcard(c('Q♥'))),
          me(Discard(c('2♠'))),
          opponent(const DrawStock()),
          opponent(Discard(c('3♠'))),
          me(TakeDiscard(c('3♠'))),
        ]),
        isEmpty,
      );
    });
  });

  group('opponentTurns', () {
    test('gives what it took, refused and threw, oldest first', () {
      expect(
        SeatKnowledge.of(
          viewWith([
            me(const PassUpcard()),
            opponent(TakeUpcard(c('Q♥'))),
            opponent(Discard(c('J♥'))),
            me(const DrawStock()),
            me(Discard(c('2♣'))),
            opponent(const DrawStock()),
            opponent(Discard(c('K♠'))),
            me(const DrawStock()),
            me(Discard(c('3♣'))),
            opponent(TakeDiscard(c('3♣'))),
            opponent(Discard(c('9♠'))),
          ]),
        ).opponentTurns,
        [
          turn(taken: 'Q♥', threw: 'J♥'),
          turn(refused: '2♣', threw: 'K♠'),
          turn(taken: '3♣', threw: '9♠'),
        ],
      );
    });

    test('a draw after two passes refuses nothing', () {
      expect(
        SeatKnowledge.of(
          viewWith([
            opponent(const PassUpcard()),
            me(const PassUpcard()),
            opponent(const DrawStock()),
            opponent(Discard(c('K♠'))),
          ]),
        ).opponentTurns,
        [turn(threw: 'K♠')],
      );
    });

    test('a turn that is not finished does not count', () {
      expect(
        SeatKnowledge.of(
          viewWith([opponent(TakeUpcard(c('Q♥'))), opponent(const BigGin())]),
        ).opponentTurns,
        isEmpty,
      );
    });
  });

  group('cardsOpponentTook', () {
    List<String> took(List<Move> history) => [
      for (final (:card, :held) in cardsOpponentTook(viewWith(history)))
        held ? '$card' : '$card discarded',
    ];

    test('is empty at the start of a hand', () {
      expect(took(const []), isEmpty);
      expect(took([opponent(const PassUpcard())]), isEmpty);
    });

    test('has the upcard and the discards taken, in order, no stock draws and '
        "none of the player's", () {
      expect(
        took([
          ...tookQueenAndThrew('J♥'),
          me(Discard(c('2♣'))),
          opponent(TakeDiscard(c('2♣'))),
          opponent(Discard(c('K♠'))),
          me(TakeDiscard(c('K♠'))),
          me(Discard(c('9♦'))),
          opponent(const DrawStock()),
          opponent(Discard(c('8♣'))),
          me(const DrawStock()),
          me(Discard(c('A♦'))),
          // Shown before its turn is over.
          opponent(TakeDiscard(c('A♦'))),
        ]),
        ['Q♥', '2♣', 'A♦'],
      );
    });

    test('keeps a card discarded again, and shows one taken back once', () {
      final again = [
        ...tookQueenAndThrew('J♥'),
        me(Discard(c('2♣'))),
        opponent(TakeDiscard(c('2♣'))),
        opponent(Discard(c('Q♥'))),
      ];
      expect(took(again), ['Q♥ discarded', '2♣']);
      expect(
        took([
          ...again,
          me(TakeDiscard(c('Q♥'))),
          me(Discard(c('9♦'))),
          opponent(const DrawStock()),
          opponent(Discard(c('8♣'))),
          me(const DrawStock()),
          me(Discard(c('Q♥'))),
          opponent(TakeDiscard(c('Q♥'))),
        ]),
        ['Q♥', '2♣'],
      );
    });

    test('a card thrown to end the hand is discarded', () {
      for (final end in <Action>[Knock(c('6♥')), Gin(c('6♥'))]) {
        expect(took([opponent(TakeDiscard(c('6♥'))), opponent(end)]), [
          '6♥ discarded',
        ]);
      }
    });

    test('a new hand starts empty', () {
      // The opponent, seat 1, took the J♣ and knocked.
      var s = newGame(100);
      for (final id in ['pass', 'take upcard J♣', 'knock, discarding 9♦']) {
        s = apply(s, legalActions(s).firstWhere((a) => a.id == id));
      }
      expect(cardsOpponentTook(viewFor(s, 0)), [(card: c('J♣'), held: true)]);
      expect(cardsOpponentTook(viewFor(nextHand(s), 0)), isEmpty);
    });
  });
}
