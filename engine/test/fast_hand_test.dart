import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:test/test.dart';

int bits(String cards) => cardsToBits(Card.parseAll(cards));

Set<Card> completing(String hand) =>
    bitsToCards(completingCards(bits(hand))).toSet();

Set<Card> cards(String s) => Card.parseAll(s).toSet();

void main() {
  test('a card is bit suit * 13 + rank - 1', () {
    expect(bits('A♣'), 1);
    expect(bits('K♣ A♦'), 1 << 12 | 1 << 13);
    expect(bits('K♠'), 1 << 51);
  });

  test('bits back to cards, in deck order', () {
    expect(bitsToCards(bits('K♠ 10♦ A♣')), Card.parseAll('A♣ 10♦ K♠'));
    expect(bitsToCards(0), isEmpty);
  });

  for (final size in [10, 11]) {
    test('deadwoodOf equals bestMelds for 2,000 hands of $size', () {
      final random = Random(size);
      for (var i = 0; i < 2000; i++) {
        final hand = (fullDeck()..shuffle(random)).sublist(0, size);
        expect(
          deadwoodOf(cardsToBits(hand)),
          bestMelds(hand).deadwoodPoints,
          reason: '$hand',
        );
      }
    });
  }

  for (final size in [10, 11]) {
    test('deadwoodOf equals bestMelds for 2,000 hands of $size cards from six '
        'neighbouring ranks', () {
      // So few ranks that runs and sets overlap.
      final random = Random(size);
      for (var i = 0; i < 2000; i++) {
        final low = 1 + random.nextInt(8);
        final near = [
          for (final c in fullDeck())
            if (c.rank >= low && c.rank < low + 6) c,
        ]..shuffle(random);
        final hand = near.sublist(0, size);
        expect(
          deadwoodOf(cardsToBits(hand)),
          bestMelds(hand).deadwoodPoints,
          reason: '$hand',
        );
      }
    });
  }

  test('deadwoodOf of melded hands', () {
    // Random hands rarely hold long runs or cards that fit two melds.
    expect(deadwoodOf(bits('A♥ 2♥ 3♥ 4♥ 5♥ 6♥ 7♥ 8♥ 9♥ 10♥ J♥')), 0);
    // 8♠ 8♥ 8♦ and 8♣ 9♣ 10♣ leave 6 + 7 + 20.
    expect(deadwoodOf(bits('6♠ 7♠ 8♠ 8♥ 8♦ 8♣ 9♣ 10♣ K♦ K♥')), 33);
    expect(deadwoodOf(bits('Q♣ K♣ A♦ 2♦')), 23);
  });

  test('a pair is completed by the other two suits', () {
    expect(completing('7♠ 7♥'), cards('7♦ 7♣'));
  });

  test('two neighbours are completed at both ends', () {
    expect(completing('7♠ 8♠'), cards('6♠ 9♠'));
    expect(completing('A♦ 2♦'), cards('3♦'));
    expect(completing('Q♦ K♦'), cards('J♦'));
  });

  test('a gap is completed in the middle', () {
    expect(completing('7♠ 9♠'), cards('8♠'));
  });

  test('runs do not go on in the next suit', () {
    expect(completing('K♣ A♦'), isEmpty);
    expect(completing('Q♣ A♦'), isEmpty);
    expect(completing('K♣ 2♦'), isEmpty);
  });

  test('a finished run is extended at both ends', () {
    expect(completing('5♥ 6♥ 7♥'), cards('4♥ 8♥'));
    expect(completing('J♠ Q♠ K♠'), cards('10♠'));
  });

  test('a finished set is extended by the last suit', () {
    expect(completing('9♥ 9♠ 9♣'), cards('9♦'));
    expect(completing('9♥ 9♠ 9♣ 9♦'), isEmpty);
  });

  test('lowersDeadwood equals trying every throw, for 1,000 hands', () {
    final random = Random(1);
    final found = {true: 0, false: 0};
    for (var i = 0; i < 1000; i++) {
      final deck = fullDeck()..shuffle(random);
      final hand = deck.sublist(0, 10);
      final card = deck[10];
      final keep = deck[random.nextInt(20)];
      final lowers = [
        for (final c in hand)
          if (c != keep)
            bestMelds([
              for (final x in [...hand, card])
                if (x != c) x,
            ]).deadwoodPoints,
      ].any((points) => points < bestMelds(hand).deadwoodPoints);
      expect(
        lowersDeadwood(
          cardsToBits(hand),
          cardsToBits([card]),
          keep: cardsToBits([keep]),
        ),
        lowers,
        reason: '$hand with $card, keeping $keep',
      );
      found[lowers] = found[lowers]! + 1;
    }
    expect(found.values, everyElement(greaterThan(100)));
  });
}
