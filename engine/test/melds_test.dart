import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

MeldResult m(String h) => bestMelds(Card.parseAll(h));

void main() {
  test('run and set', () {
    final r = m('7♠ 8♠ 9♠ K♥ K♦ K♣ 2♦ 3♦ 4♣ J♥');
    expect(r.deadwoodPoints, 19);
    expect(r.melds.length, 2);
  });

  test('ace is low, Q-K-A is not a run', () {
    expect(m('A♥ 2♥ 3♥').deadwoodPoints, 0);
    expect(m('Q♥ K♥ A♥').deadwoodPoints, 21);
  });

  test('overlapping card goes where deadwood is lowest', () {
    // 7♠ can join the run 7♠8♠9♠ or the set 7♥7♦7♠; both melds cannot hold it.
    // Run uses it: set breaks, deadwood 7+7 = 14. Set uses it: run breaks, deadwood 8+9 = 17.
    expect(m('7♠ 8♠ 9♠ 7♥ 7♦').deadwoodPoints, 14);
  });

  test('four of a kind and long run', () {
    expect(m('5♣ 5♦ 5♥ 5♠ 9♣ 10♣ J♣ Q♣ K♣ A♦').deadwoodPoints, 1);
  });

  test('spike positions', () {
    // after discarding K♦
    expect(m('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥').deadwoodPoints, 2);
    // gin after discarding 8♣
    expect(m('A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 10♦ J♦ Q♦').deadwoodPoints, 0);
  });

  test(
    'no melds',
    () => expect(m('4♠ 9♦ Q♣ 2♣ J♦').deadwoodPoints, 4 + 9 + 10 + 2 + 10),
  );

  test('random hands: melds are disjoint, valid, and cover the hand', () {
    final rnd = Random(1);
    for (var i = 0; i < 500; i++) {
      final hand = (fullDeck()..shuffle(rnd)).take(11).toList();
      final r = bestMelds(hand);
      final used = [...r.melds.expand((x) => x), ...r.deadwood];
      expect(used.toSet(), hand.toSet());
      expect(used.length, hand.length);
      expect(r.melds.every(isMeld), isTrue);
      expect(r.deadwoodPoints, greaterThanOrEqualTo(0));
    }
  });

  test('isMeld rejects what is not a meld', () {
    for (final bad in ['Q♥ K♥ A♥', '7♠ 8♥ 9♠', '7♠ 8♠ 10♠', '7♠ 7♠ 7♥', '7♠ 8♠', '7♠ 7♥ 7♦ 7♣ 7♠']) {
      expect(isMeld(Card.parseAll(bad)), isFalse, reason: bad);
    }
    for (final good in ['A♣ 2♣ 3♣', 'J♦ Q♦ K♦', '9♥ 7♥ 8♥', '7♠ 7♥ 7♦ 7♣']) {
      expect(isMeld(Card.parseAll(good)), isTrue, reason: good);
    }
  });
}
