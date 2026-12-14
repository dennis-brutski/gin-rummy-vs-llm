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

  group('meldChoices', () {
    List<String> texts(List<List<Card>> melds) => [
      for (final meld in melds) meld.join(' '),
    ];

    test('hand A has two ways, lowest deadwood first', () {
      final ways = meldChoices(Card.parseAll('A♠ 2♥ 3♥ 4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦'));
      expect(ways, hasLength(2));
      expect(ways[0].deadwoodPoints, 6);
      expect(
        texts(ways[0].melds),
        unorderedEquals(['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦']),
      );
      expect(ways[1].deadwoodPoints, 9);
      expect(
        texts(ways[1].melds),
        unorderedEquals(['2♥ 3♥ 4♥', '7♦ 8♦ 9♦ 10♦']),
      );
    });

    test('a long run counts once, not as two short ones', () {
      final ways = meldChoices(Card.parseAll('3♥ 4♥ 5♥ 6♥ 7♥ 8♥'));
      expect(ways, hasLength(1));
      expect(texts(ways.single.melds), ['3♥ 4♥ 5♥ 6♥ 7♥ 8♥']);
    });

    test('a hand without melds has one way with no melds', () {
      final ways = meldChoices(Card.parseAll('2♥ 5♣ 9♦'));
      expect(ways, hasLength(1));
      expect(ways.single.melds, isEmpty);
      expect(ways.single.deadwoodPoints, 16);
    });

    test('dealt hands: first is the best, every card once in each', () {
      for (var seed = 1; seed <= 200; seed++) {
        final hand = newGame(seed).hands[0];
        final ways = meldChoices(hand);
        expect(ways.first.deadwoodPoints, bestMelds(hand).deadwoodPoints);
        for (final w in ways) {
          final used = [...w.melds.expand((m) => m), ...w.deadwood];
          expect(used, unorderedEquals(hand), reason: 'seed $seed');
          expect(w.melds.every(isMeld), isTrue);
        }
      }
    });
  });
}
