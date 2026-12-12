import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

List<Card> h(String s) => Card.parseAll(s);

void main() {
  test('knock wins by the difference', () {
    final r = scoreHand(
      knocker: 0,
      kind: EndKind.knock,
      knockerHand: h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥'), // deadwood 2
      defenderHand: h('K♥ K♦ Q♥ Q♦ 4♦ 7♦ 8♥ 3♥ 6♠ J♠'), // no melds, no lay-offs: 78
    );
    expect((r.winner, r.points, r.undercut), (0, 76, false));
  });

  test('undercut on equal deadwood', () {
    final r = scoreHand(
      knocker: 0,
      kind: EndKind.knock,
      knockerHand: h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 8♦'), // 8
      defenderHand: h('7♥ 7♦ 7♣ 2♦ 3♦ 4♦ J♥ Q♥ K♥ 8♠'), // three melds, 8♠ left: 8
    );
    expect((r.winner, r.points, r.undercut), (1, 25, true));
  });

  test('undercut on lower defender deadwood', () {
    final r = scoreHand(
      knocker: 0,
      kind: EndKind.knock,
      knockerHand: h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 8♦'), // 8
      // three melds, 3♠ left: 3
      defenderHand: h('7♥ 7♦ 7♣ 2♦ 3♦ 4♦ J♥ Q♥ K♥ 3♠'),
    );
    expect((r.winner, r.points, r.undercut), (1, 30, true));
  });

  test('lay-offs pick the meld that lowers deadwood most', () {
    final r = layOff(h('5♠ 4♠'), [h('5♥ 5♦ 5♣'), h('6♠ 7♠ 8♠')]);
    expect(r.laidOff.toSet(), h('5♠ 4♠').toSet());
    expect(r.melds.deadwoodPoints, 0);
  });

  test('lay-offs chain on a run', () {
    final r = layOff(h('9♠ 10♠ K♦'), [h('6♠ 7♠ 8♠')]);
    expect(r.laidOff.toSet(), h('9♠ 10♠').toSet());
    expect(r.melds.deadwoodPoints, 10);
  });

  test('lay-off onto a set', () {
    expect(layOff(h('5♠ Q♦'), [h('5♥ 5♦ 5♣')]).laidOff, h('5♠'));
  });

  test('no lay-offs on gin', () {
    final r = scoreHand(
      knocker: 1,
      kind: EndKind.gin,
      knockerHand: h('6♠ 7♠ 8♠ K♥ K♦ K♣ 2♦ 3♦ 4♦ 5♦'),
      // run 2♣3♣4♣, deadwood 55; 9♠ 10♠ would lay off on a knock
      defenderHand: h('9♠ 10♠ 2♣ 3♣ 4♣ 7♥ 8♥ Q♣ J♦ A♥'),
    );
    expect(r.laidOff, isEmpty);
    expect((r.winner, r.points), (1, 25 + 55));
  });

  test('big gin', () {
    final r = scoreHand(
      knocker: 0,
      kind: EndKind.bigGin,
      knockerHand: h('6♠ 7♠ 8♠ K♥ K♦ K♣ 2♦ 3♦ 4♦ 5♦ 6♦'),
      defenderHand: h('9♠ 10♠ 2♣ 3♣ 4♣ 7♥ 8♥ Q♣ J♦ A♥'),
    );
    expect((r.winner, r.points), (0, 31 + 55));
  });

  group('bonus', () {
    HandResult score(EndKind kind, String knocker, String defender) =>
        scoreHand(
          knocker: 0,
          kind: kind,
          knockerHand: h(knocker),
          defenderHand: h(defender),
        );

    test('a knock has none', () {
      final r = score(
        EndKind.knock,
        'A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥',
        'K♥ K♦ Q♥ Q♦ 4♦ 7♦ 8♥ 3♥ 6♠ J♠',
      );
      expect((r.undercut, r.bonus), (false, 0));
    });

    test('an undercut has 25', () {
      final r = score(
        EndKind.knock,
        'A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 8♦',
        '7♥ 7♦ 7♣ 2♦ 3♦ 4♦ J♥ Q♥ K♥ 3♠',
      );
      expect((r.undercut, r.bonus, r.points - r.bonus), (true, 25, 5));
    });

    test('gin has 25', () {
      final r = score(
        EndKind.gin,
        '6♠ 7♠ 8♠ K♥ K♦ K♣ 2♦ 3♦ 4♦ 5♦',
        '9♠ 10♠ 2♣ 3♣ 4♣ 7♥ 8♥ Q♣ J♦ A♥',
      );
      expect((r.bonus, r.points - r.bonus), (25, 55));
    });

    test('big gin has 31', () {
      final r = score(
        EndKind.bigGin,
        '6♠ 7♠ 8♠ K♥ K♦ K♣ 2♦ 3♦ 4♦ 5♦ 6♦',
        '9♠ 10♠ 2♣ 3♣ 4♣ 7♥ 8♥ Q♣ J♦ A♥',
      );
      expect((r.bonus, r.points - r.bonus), (31, 55));
    });

    test('a drawn hand has none', () {
      expect(HandResult.drawn.bonus, 0);
    });
  });
}
