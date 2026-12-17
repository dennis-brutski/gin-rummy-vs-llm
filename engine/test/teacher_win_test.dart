import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/win_chances.dart';
import 'package:test/test.dart';

import 'teacher_test.dart' show c, errors, positions, values;

TeacherPlayer teacherWin({int deals = 160, double margin = 2}) => TeacherPlayer(
  seed: 1,
  deals: deals,
  margin: margin,
  goal: TeacherGoal.winChance,
);

/// What the table says, in percent.
double percent(int mine, int theirs, {required bool dealing}) =>
    WinChances.careful.steps(mine: mine, theirs: theirs, dealing: dealing) /
    1000;

/// Seat [seat] to throw one of 11 cards late in a hand. The opponent has taken
/// all of its 10 cards from the discard pile, so only the order of the [stock]
/// is unknown.
PlayerView late({
  required String hand,
  required String opponentHas,
  required String stock,
  int seat = 0,
  int handNo = 1,
  List<int> scores = const [0, 0],
}) {
  final own = Card.parseAll(hand);
  final has = Card.parseAll(opponentHas);
  final left = Card.parseAll(stock);
  final pile = [
    for (final card in fullDeck())
      if (!own.contains(card) && !has.contains(card) && !left.contains(card))
        card,
  ];
  return PlayerView(
    seat: seat,
    hand: own,
    discardPile: pile,
    stockCount: left.length,
    history: [
      for (final card in has) (seat: 1 - seat, action: TakeDiscard(card)),
      for (final card in pile.take(25)) (seat: seat, action: Discard(card)),
    ],
    scores: scores,
    phase: Phase.discard,
    handNo: handNo,
    takenThisTurn: null,
  );
}

void main() {
  test('is called teacher-win; points stay the default', () {
    expect(teacherWin().name, 'teacher-win');
    expect(TeacherPlayer(seed: 1).goal, TeacherGoal.points);
    expect(TeacherPlayer(seed: 1).name, 'teacher');
  });

  group('the value is the chance to win from the score after the hand', () {
    // Seat 1 deals the odd hands, and the deal alternates.
    for (final (:seat, :handNo, :dealsNext) in [
      (seat: 0, handNo: 1, dealsNext: true),
      (seat: 1, handNo: 1, dealsNext: false),
      (seat: 0, handNo: 4, dealsNext: false),
      (seat: 1, handNo: 4, dealsNext: true),
    ]) {
      test('for seat $seat in hand $handNo', () async {
        final view = late(
          hand: '10♥ J♥ Q♥ K♥ 8♠ 8♦ 8♣ A♣ 2♣ 3♣ K♠',
          // No melds, 59 deadwood.
          opponentHas: '4♣ 6♦ 9♦ J♦ 2♥ 5♥ 7♥ 4♠ 9♠ 3♦',
          stock: '2♠ 3♠',
          seat: seat,
          handNo: handNo,
          scores: seat == 0 ? const [5, 40] : const [40, 5],
        );
        final d = await teacherWin(deals: 4)
            .decide(view, [Gin(c('K♠')), Discard(c('K♠')), Discard(c('8♠'))]);
        expect(values(d), {
          'gin, discarding K♠': percent(5 + 59 + 25, 40, dealing: dealsNext),
          // With 2 cards left a discard ends the hand as a draw.
          'discard K♠': percent(5, 40, dealing: dealsNext),
          'discard 8♠': percent(5, 40, dealing: dealsNext),
        });
        expect(
          percent(89, 40, dealing: true),
          isNot(percent(89, 40, dealing: false)),
        );
        expect(
          percent(5, 40, dealing: true),
          isNot(percent(5, 40, dealing: false)),
        );
      });
    }

    test('also when the opponent wins it, on the same deals', () async {
      // Only the 9♣ gives the opponent gin, for 25 and the player's 10; with
      // another card the hand is drawn.
      final view = late(
        hand: '10♥ J♥ Q♥ K♥ 8♠ 8♦ 8♣ A♣ 3♦ 6♠ K♠',
        opponentHas: '4♦ 5♦ 6♦ 7♦ 4♣ 5♣ 6♣ 9♦ 9♠ K♦',
        stock: '9♣ 2♥ Q♠',
        scores: const [20, 30],
      );
      final legal = [Discard(c('K♠')), Knock(c('K♠'))];
      const n = 30;
      final byPoints = await TeacherPlayer(
        seed: 1,
        deals: n,
      ).decide(view, legal);
      final lost = (-values(byPoints)['discard K♠']! * n / 35).round();
      expect(lost, inInclusiveRange(1, n - 1));

      final d = await teacherWin(deals: n).decide(view, legal);
      final ifLost = percent(20, 65, dealing: true);
      final ifDrawn = percent(20, 30, dealing: true);
      final knocked = percent(38, 30, dealing: true);
      expect(d.meta['base'], 'discard K♠');
      expect(
        values(d)['discard K♠'],
        closeTo((lost * ifLost + (n - lost) * ifDrawn) / n, 1e-9),
      );
      expect(values(d)['knock, discarding K♠'], knocked);
      // In percent too: the sample variance of a value that comes up `lost`
      // times in n.
      expect(
        errors(d)['knock, discarding K♠'],
        closeTo(
          (ifDrawn - ifLost) * sqrt(lost * (n - lost) / (n - 1)) / n,
          1e-9,
        ),
      );
    });
  });

  test('knocks with 5 deadwood where that wins the game', () async {
    // Once the K♣ is thrown, the jacks and the threes leave A♠ 2♠ 2♦: the
    // player can knock, or wait for gin. Both have drawn from the stock and
    // thrown every turn; the first card of the pile was the upcard.
    final hand = Card.parseAll('J♣ J♦ J♠ J♥ A♠ 2♠ 3♠ 3♥ 2♦ 3♦ K♣');
    final pile = Card.parseAll('K♠ Q♥ Q♦ K♥ 10♥ 10♦ 9♦ 9♠ 8♣');
    final view = PlayerView(
      seat: 0,
      hand: hand,
      discardPile: pile,
      stockCount: 52 - 11 - 10 - 9,
      history: [
        (seat: 0, action: const PassUpcard()),
        (seat: 1, action: const PassUpcard()),
        for (final (i, card) in pile.skip(1).indexed) ...[
          (seat: i % 2, action: const DrawStock()),
          (seat: i % 2, action: Discard(card)),
        ],
        (seat: 0, action: const DrawStock()),
      ],
      scores: const [95, 50],
      phase: Phase.discard,
      handNo: 1,
      takenThisTurn: null,
    );
    final legal = [for (final card in hand) Discard(card), Knock(c('K♣'))];
    final byPoints = await TeacherPlayer(seed: 1).decide(view, legal);
    expect(byPoints.action, Discard(c('K♣')));
    expect(
      values(byPoints)['discard K♣'],
      greaterThan(values(byPoints)['knock, discarding K♣']!),
    );
    final byWinChance = await teacherWin().decide(view, legal);
    expect(byWinChance.action, Knock(c('K♣')));
    expect(byWinChance.meta['base'], byPoints.meta['base']);
  });

  test('values are percent and errors numbers, 0 for equal results', () async {
    var equal = 0;
    for (final (s, legal) in await positions(4)) {
      final view = viewFor(s, s.turn);
      final d = await teacherWin(deals: 5).decide(view, legal);
      final ids = {for (final a in legal) a.id};
      expect(values(d).keys.toSet(), ids);
      expect(errors(d).keys.toSet(), ids);
      expect(values(d).values, everyElement(inInclusiveRange(0, 100)));
      for (final error in errors(d).values) {
        expect(error.isFinite && error >= 0, isTrue, reason: '$error');
      }
      // Same deals and playouts: equal points on each deal are equal chances.
      final byPoints = await TeacherPlayer(
        seed: 1,
        deals: 5,
      ).decide(view, legal);
      expect(d.meta['base'], byPoints.meta['base']);
      for (final id in ids) {
        if (errors(byPoints)[id] != 0 ||
            values(byPoints)[id] != values(byPoints)[d.meta['base']]) {
          continue;
        }
        expect(errors(d)[id], 0, reason: id);
        if (id != d.meta['base']) equal++;
      }
    }
    expect(equal, isPositive);
  });

  test(
    'the same seed and position give the same, whatever is hidden',
    () async {
      final random = Random(1);
      for (final (s, legal) in await positions(3)) {
        final view = viewFor(s, s.turn);
        final known = knownOpponentCards(view);
        final hidden = [
          ...s.stock,
          for (final card in s.hands[1 - s.turn])
            if (!known.contains(card)) card,
        ]..shuffle(random);
        final other = GameState.debug(
          seed: s.seed,
          handNo: s.handNo,
          dealer: s.dealer,
          turn: s.turn,
          phase: s.phase,
          hands: [...s.hands]
            ..[1 - s.turn] = [...known, ...hidden.take(10 - known.length)],
          stock: hidden.sublist(10 - known.length),
          discardPile: s.discardPile,
          scores: s.scores,
          handsWon: s.handsWon,
          history: s.history,
          takenThisTurn: s.takenThisTurn,
          lastHand: s.lastHand,
          finalScores: s.finalScores,
        );
        expect(other.stock, isNot(s.stock));
        final d = await teacherWin(deals: 5).decide(view, legal);
        final again = await teacherWin(deals: 5).decide(view, legal);
        expect(again.action, d.action);
        expect(again.meta, d.meta);
        final e = await teacherWin(deals: 5)
            .decide(viewFor(other, other.turn), legal);
        expect(e.action, d.action);
        expect(e.meta, d.meta);
      }
    },
  );
}
