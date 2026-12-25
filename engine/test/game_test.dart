import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

List<Card> h(String s) => Card.parseAll(s);

/// A position with the given hands; [stockSize] cards of the rest form the
/// stock, the others the discard pile, so all 52 cards are in play.
GameState position({
  required List<Card> hand0,
  required List<Card> hand1,
  required Phase phase,
  int turn = 0,
  int stockSize = 20,
  List<int> scores = const [0, 0],
  List<int> handsWon = const [0, 0],
  Card? takenThisTurn,
}) {
  final rest = [
    for (final c in fullDeck())
      if (!hand0.contains(c) && !hand1.contains(c)) c,
  ];
  return GameState.debug(
    seed: 1,
    handNo: 3,
    dealer: 1,
    turn: turn,
    phase: phase,
    hands: [hand0, hand1],
    stock: rest.sublist(0, stockSize),
    discardPile: rest.sublist(stockSize),
    scores: scores,
    handsWon: handsWon,
    history: const [],
    takenThisTurn: takenThisTurn,
    lastHand: null,
    finalScores: null,
  );
}

// Seat 0 after a draw: discarding K♦ leaves deadwood 2 (Task 2 spike position).
final knockHand = h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥ K♦');
// Sets of 7s and run 8♥-10♥; 6♠ 4♣ 4♥ 3♣ left (17), none lays off on knockHand.
final defenderHand = h('7♥ 7♦ 7♣ 8♥ 9♥ 10♥ 6♠ 4♣ 4♥ 3♣');

void main() {
  test('new game deals 10 + 10, one upcard, 31 in stock', () {
    final s = newGame(42);
    expect(
      [
        s.hands[0].length,
        s.hands[1].length,
        s.discardPile.length,
        s.stock.length,
      ],
      [10, 10, 1, 31],
    );
    expect((s.phase, s.turn, s.dealer), (Phase.upcard, 0, 1));
    expect(s.handNo, 1);
    expect(
      [s.scores, s.handsWon],
      [
        [0, 0],
        [0, 0],
      ],
    );
  });

  test(
    'same seed, same deal',
    () => expect(newGame(7).hands, newGame(7).hands),
  );

  test('different seeds, different deals', () {
    expect(newGame(7).hands, isNot(newGame(8).hands));
  });

  test('upcard taken: discard phase, 11 cards', () {
    final s = newGame(42);
    final up = s.discardPile.last;
    final t = apply(s, TakeUpcard(up));
    expect((t.phase, t.turn, t.hands[0].length), (Phase.discard, 0, 11));
    expect(t.takenThisTurn, up);
    expect(t.discardPile, isEmpty);
  });

  test('upcard phase offers take and pass', () {
    final s = newGame(42);
    expect(legalActions(s), [TakeUpcard(s.discardPile.last), PassUpcard()]);
  });

  test('both pass: non-dealer draws from stock', () {
    var s = apply(newGame(42), PassUpcard());
    expect((s.phase, s.turn), (Phase.upcard, 1));
    s = apply(s, PassUpcard());
    expect((s.phase, s.turn), (Phase.draw, 0));
    expect(legalActions(s), [DrawStock()]);
  });

  test('dealer takes the upcard after non-dealer passes', () {
    final s0 = newGame(42);
    final up = s0.discardPile.last;
    var s = apply(apply(s0, PassUpcard()), TakeUpcard(up));
    expect((s.phase, s.turn, s.hands[1].length), (Phase.discard, 1, 11));
    final d = legalActions(s).whereType<Discard>().first;
    s = apply(s, d);
    expect((s.phase, s.turn), (Phase.draw, 0));
    expect(legalActions(s), [DrawStock(), TakeDiscard(d.card)]);
  });

  test('draw stock takes the top card', () {
    final s = apply(apply(newGame(42), PassUpcard()), PassUpcard());
    final top = s.stock.last;
    final t = apply(s, DrawStock());
    expect(t.hands[0], contains(top));
    expect(
      (t.stock.length, t.phase, t.takenThisTurn),
      (30, Phase.discard, null),
    );
  });

  test('take discard moves the top discard into the hand', () {
    final s = position(
      hand0: knockHand.sublist(0, 10),
      hand1: defenderHand,
      phase: Phase.draw,
    );
    final top = s.discardPile.last;
    final t = apply(s, TakeDiscard(top));
    expect(t.hands[0], contains(top));
    expect(
      (t.discardPile.length, t.phase, t.takenThisTurn),
      (s.discardPile.length - 1, Phase.discard, top),
    );
  });

  test('cannot discard the card just taken', () {
    final s = newGame(42);
    final up = s.discardPile.last;
    final t = apply(s, TakeUpcard(up));
    expect(
      legalActions(t).whereType<Discard>().map((d) => d.card),
      isNot(contains(up)),
    );
  });

  test('knock and gin offered only when deadwood allows', () {
    final s = position(
      hand0: knockHand,
      hand1: defenderHand,
      phase: Phase.discard,
    );
    final legal = legalActions(s);
    expect(legal, contains(Knock(Card.parse('K♦'))));
    expect(legal, contains(Knock(Card.parse('2♥'))));
    expect(legal, isNot(contains(Knock(Card.parse('A♠')))));
    expect(legal, contains(Discard(Card.parse('A♠'))));
    expect(legal.whereType<Gin>(), isEmpty);
    expect(legal.whereType<BigGin>(), isEmpty);
  });

  test('gin offered instead of knock at 0 deadwood', () {
    final s = position(
      hand0: h('A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 10♦ J♦ Q♦ 8♣'),
      hand1: h('7♠ 8♠ 9♠ K♥ K♦ K♣ 2♦ 3♦ 5♣ 9♦'),
      phase: Phase.discard,
    );
    final legal = legalActions(s);
    expect(legal, contains(Gin(Card.parse('8♣'))));
    expect(legal, isNot(contains(Knock(Card.parse('8♣')))));
    expect(legal.whereType<BigGin>(), isEmpty);
  });

  test('big gin offered when all 11 cards meld', () {
    final s = position(
      hand0: h('2♠ 3♠ 4♠ K♥ K♦ K♣ 2♦ 3♦ 4♦ 5♦ 6♦'),
      hand1: defenderHand,
      phase: Phase.discard,
    );
    expect(legalActions(s).first, BigGin());
    final t = apply(s, BigGin());
    expect(
      (t.phase, t.lastHand!.kind, t.lastHand!.points),
      (Phase.handOver, EndKind.bigGin, 31 + 17),
    );
    expect(t.scores, [48, 0]);
  });

  test('hand is a draw when 2 cards remain after a discard', () {
    var s = position(
      hand0: knockHand.sublist(0, 10),
      hand1: defenderHand,
      phase: Phase.draw,
      stockSize: 3,
      scores: [30, 40],
      handsWon: [1, 2],
    );
    s = apply(s, DrawStock());
    expect((s.stock.length, s.phase), (2, Phase.discard));
    s = apply(s, legalActions(s).whereType<Discard>().first);
    expect(s.phase, Phase.handOver);
    expect(s.lastHand!.kind, EndKind.draw);
    expect(
      [s.scores, s.handsWon],
      [
        [30, 40],
        [1, 2],
      ],
    );
    expect(legalActions(s), isEmpty);
  });

  test('discard with more than 2 in stock passes the turn', () {
    var s = position(
      hand0: knockHand.sublist(0, 10),
      hand1: defenderHand,
      phase: Phase.draw,
      stockSize: 4,
    );
    s = apply(s, DrawStock());
    s = apply(s, legalActions(s).whereType<Discard>().first);
    expect((s.phase, s.turn, s.stock.length), (Phase.draw, 1, 3));
  });

  group('turns without a stock draw', () {
    // Seat 1 has 9 cards in melds and one loose card, so it can knock on any
    // turn that leaves it a loose card of 10 points or less.
    GameState start() => position(
      hand0: defenderHand,
      hand1: knockHand.sublist(0, 10),
      phase: Phase.draw,
      scores: [30, 40],
      handsWon: [1, 2],
    );

    /// The card held longest outside the first nine: never the one just taken.
    Card loose(GameState s) => s.hands[s.turn][9];

    /// [turns] turns that each take the top discard and discard [loose].
    GameState takeTurns(GameState s, int turns) {
      for (var i = 0; i < turns; i++) {
        s = apply(s, TakeDiscard(s.discardPile.last));
        s = apply(s, Discard(loose(s)));
      }
      return s;
    }

    test('the 20th in a row ends the hand as a draw', () {
      var s = takeTurns(start(), 19);
      expect(s.phase, Phase.draw);
      s = takeTurns(s, 1);
      expect(s.phase, Phase.handOver);
      expect(s.lastHand!.kind, EndKind.draw);
      expect(
        [s.scores, s.handsWon],
        [
          [30, 40],
          [1, 2],
        ],
      );
      expect(legalActions(s), isEmpty);
      final n = nextHand(s);
      expect((n.handNo, n.phase), (4, Phase.upcard));
      expect(n.scores, [30, 40]);
    });

    test('a stock draw starts the count again', () {
      var s = takeTurns(start(), 19);
      s = apply(s, DrawStock());
      s = apply(s, Discard(loose(s)));
      s = takeTurns(s, 19);
      expect(s.phase, Phase.draw);
      s = takeTurns(s, 1);
      expect(s.phase, Phase.handOver);
      expect(s.lastHand!.kind, EndKind.draw);
    });

    test('taking the upcard counts, passing it does not', () {
      var s = apply(newGame(42), PassUpcard());
      s = apply(s, TakeUpcard(s.discardPile.last));
      s = apply(s, Discard(loose(s)));
      s = takeTurns(s, 18);
      expect(s.phase, Phase.draw);
      s = takeTurns(s, 1);
      expect(s.phase, Phase.handOver);
      expect(s.lastHand!.kind, EndKind.draw);
    });

    test('a knock on the 20th turn still wins', () {
      var s = takeTurns(start(), 19);
      s = apply(s, TakeDiscard(s.discardPile.last));
      s = apply(s, Knock(loose(s)));
      expect(s.phase, Phase.handOver);
      expect((s.lastHand!.kind, s.lastHand!.winner), (EndKind.knock, 1));
      expect(s.scores[1], greaterThan(40));
    });
  });

  test('knock ends the hand and adds points', () {
    final s = position(
      hand0: knockHand,
      hand1: defenderHand,
      phase: Phase.discard,
      scores: [10, 20],
      handsWon: [1, 1],
    );
    final t = apply(s, Knock(Card.parse('K♦')));
    expect(t.phase, Phase.handOver);
    expect(
      (t.lastHand!.kind, t.lastHand!.winner, t.lastHand!.points),
      (EndKind.knock, 0, 15),
    );
    expect(
      [t.scores, t.handsWon],
      [
        [25, 20],
        [2, 1],
      ],
    );
    expect(t.discardPile.last, Card.parse('K♦'));
    expect(t.finalScores, isNull);
  });

  test('undercut scores for the defender', () {
    // Discarding K♠ leaves 7♥ 7♦ 7♣ + 8♥-J♥, deadwood 4♦ 2♣ A♥ = 7.
    // The defender's deadwood is 2: undercut, 7 - 2 + 25.
    final s = position(
      hand0: h('7♥ 7♦ 7♣ 8♥ 9♥ 10♥ J♥ 4♦ 2♣ A♥ K♠'),
      hand1: h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥'),
      phase: Phase.discard,
    );
    final t = apply(s, Knock(Card.parse('K♠')));
    expect(
      (t.lastHand!.winner, t.lastHand!.undercut, t.lastHand!.points),
      (1, true, 30),
    );
    expect(
      [t.scores, t.handsWon],
      [
        [0, 30],
        [0, 1],
      ],
    );
  });

  test('reaching 100 ends the game with bonuses', () {
    final s = position(
      hand0: knockHand,
      hand1: defenderHand,
      phase: Phase.discard,
      scores: [90, 20],
      handsWon: [3, 1],
    );
    final t = apply(s, Knock(Card.parse('K♦')));
    expect(t.lastHand!.points, 15);
    expect(t.phase, Phase.gameOver);
    expect(t.scores, [105, 20]);
    expect(t.finalScores, [105 + 100 + 4 * 25, 20 + 1 * 25]);
    expect(legalActions(t), isEmpty);
  });

  test('the hand is over at the end of a hand or the game, not before', () {
    for (final phase in Phase.values) {
      final s = position(hand0: const [], hand1: const [], phase: phase);
      expect(
        s.isHandOver,
        phase == Phase.handOver || phase == Phase.gameOver,
        reason: phase.name,
      );
    }
  });

  test('next hand: dealer switches, scores carry, fresh deal', () {
    final s = apply(
      position(
        hand0: knockHand,
        hand1: defenderHand,
        phase: Phase.discard,
        scores: [10, 20],
        handsWon: [1, 1],
      ),
      Knock(Card.parse('K♦')),
    );
    final n = nextHand(s);
    expect((n.handNo, n.dealer, n.turn, n.phase), (4, 0, 1, Phase.upcard));
    expect(
      [n.scores, n.handsWon],
      [
        [25, 20],
        [2, 1],
      ],
    );
    expect(
      [
        n.hands[0].length,
        n.hands[1].length,
        n.discardPile.length,
        n.stock.length,
      ],
      [10, 10, 1, 31],
    );
    expect(n.history, isEmpty);
    expect(n.takenThisTurn, isNull);
    expect(cardsInPlay(n), 52);
  });

  test('next hand outside handOver throws', () {
    expect(() => nextHand(newGame(1)), throwsStateError);
  });

  test('history records the hand\'s moves', () {
    final s = apply(apply(newGame(42), PassUpcard()), PassUpcard());
    expect(s.history, [
      (seat: 0, action: PassUpcard()),
      (seat: 1, action: PassUpcard()),
    ]);
  });

  test('state lists are unmodifiable', () {
    final s = newGame(1);
    expect(() => s.hands[0].add(s.stock.first), throwsUnsupportedError);
    expect(() => s.stock.removeLast(), throwsUnsupportedError);
  });

  test('52 cards in play through a game', () {
    var s = newGame(3);
    for (var i = 0; i < 200 && s.phase != Phase.gameOver; i++) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final legal = legalActions(s);
      s = apply(s, legal[i % legal.length]);
      expect(cardsInPlay(s), 52);
    }
  });

  test(
    'illegal action throws',
    () => expect(() => apply(newGame(1), DrawStock()), throwsArgumentError),
  );

  test('action ids', () {
    expect(Knock(Card.parse('K♦')).id, 'knock, discarding K♦');
    expect(TakeDiscard(Card.parse('9♠')).id, 'take discard 9♠');
    expect(DrawStock().id, 'draw stock');
    expect(TakeUpcard(Card.parse('9♠')).id, 'take upcard 9♠');
    expect(PassUpcard().id, 'pass');
    expect(Discard(Card.parse('Q♠')).id, 'discard Q♠');
    expect(Gin(Card.parse('8♣')).id, 'gin, discarding 8♣');
    expect(BigGin().id, 'big gin');
  });

  test('actions compare by value', () {
    expect(Discard(Card.parse('Q♠')), Discard(Card.parse('Q♠')));
    expect(Discard(Card.parse('Q♠')), isNot(Knock(Card.parse('Q♠'))));
  });

  group('knock with chosen melds', () {
    final kd = Card.parse('K♦');
    final fours = [h('4♣ 4♥ 4♠'), h('7♦ 8♦ 9♦ 10♦')];
    final hearts = [h('2♥ 3♥ 4♥'), h('7♦ 8♦ 9♦ 10♦')];
    final handAK = h('A♠ 2♥ 3♥ 4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦ K♦');
    final other = h('10♠ J♠ Q♠ K♣ K♥ 5♣ 5♦ 5♠ 8♣ 6♥');
    GameState knockPosition() =>
        position(hand0: handAK, hand1: other, phase: Phase.discard);

    test('id lists the melds sorted, whatever order they came in', () {
      final k = Knock(kd, melds: [h('10♦ 9♦ 8♦ 7♦'), h('3♥ 4♥ 2♥')]);
      const id = 'knock, discarding K♦, melding 2♥ 3♥ 4♥ / 7♦ 8♦ 9♦ 10♦';
      expect(k.id, id);
      expect(actionFromId(id).id, id);
      expect(actionFromId(id), isA<Knock>());
      expect(Knock(kd).id, 'knock, discarding K♦');
      expect(
        Knock(kd, melds: [h('4♠ 4♣ 4♥')]).id,
        'knock, discarding K♦, melding 4♣ 4♥ 4♠',
      );
    });

    test('actionFromId refuses a melding id not in its exact form', () {
      for (final bad in [
        'knock, discarding K♦, melding 4♥ 3♥ 2♥',
        'knock, discarding K♦, melding ',
        'knock, discarding K♦, melding x',
      ]) {
        expect(() => actionFromId(bad), throwsFormatException, reason: bad);
      }
    });

    test('isLegal takes the plain knock and either grouping', () {
      final s = knockPosition();
      expect(isLegal(s, Knock(kd)), isTrue);
      expect(isLegal(s, Knock(kd, melds: fours)), isTrue);
      expect(isLegal(s, Knock(kd, melds: hearts)), isTrue);
      expect(isLegal(s, Discard(kd)), isTrue);
      expect(isLegal(s, const DrawStock()), isFalse);
    });

    final bad = <String, List<List<Card>>>{
      'not a meld': [h('2♥ 3♥'), h('7♦ 8♦ 9♦ 10♦')],
      'a card twice': [h('2♥ 3♥ 4♥'), h('4♣ 4♥ 4♠'), h('7♦ 8♦ 9♦ 10♦')],
      'a card not in hand': [h('4♣ 4♥ 4♠'), h('7♦ 8♦ 9♦ 10♦ J♦')],
      'more than 10 left': [h('4♣ 4♥ 4♠')],
      'no melds': [],
    };
    for (final MapEntry(key: why, value: melds) in bad.entries) {
      test('isLegal and apply refuse a knock with $why', () {
        final s = knockPosition();
        final k = Knock(kd, melds: melds);
        expect(isLegal(s, k), isFalse);
        expect(() => apply(s, k), throwsArgumentError);
      });
    }

    test('isLegal and apply refuse a meld with the discard', () {
      final jd = Card.parse('J♦');
      final s = position(
        hand0: h('A♠ 2♥ 3♥ 4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦ J♦'),
        hand1: other,
        phase: Phase.discard,
      );
      expect(isLegal(s, Knock(jd)), isTrue);
      final k = Knock(jd, melds: [h('4♣ 4♥ 4♠'), h('7♦ 8♦ 9♦ 10♦ J♦')]);
      expect(isLegal(s, k), isFalse);
      expect(() => apply(s, k), throwsArgumentError);
    });

    test('isLegal refuses melds when the plain knock is not legal', () {
      final s = position(
        hand0: handAK,
        hand1: other,
        phase: Phase.draw,
        stockSize: 20,
      );
      expect(isLegal(s, Knock(kd, melds: fours)), isFalse);
    });

    test('apply scores the knock with the chosen melds', () {
      final s = knockPosition();
      final t = apply(s, Knock(kd, melds: hearts));
      expect(t.lastHand!.knockerMelds!.deadwoodPoints, 9);
      expect(t.history.last.action.id, Knock(kd, melds: hearts).id);
      final plain = apply(s, Knock(kd));
      expect(plain.lastHand!.knockerMelds!.deadwoodPoints, 6);
    });
  });
}
