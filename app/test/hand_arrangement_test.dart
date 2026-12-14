import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_engine/gin_engine.dart';

List<Card> c(String text) => Card.parseAll(text);
Card one(String text) => Card.parse(text);

List<String> texts(HandArrangement a) => [
  for (final g in a.groups) g.join(' '),
];

const handA = 'A♠ 2♥ 3♥ 4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦';

void main() {
  late HandArrangement sorted;

  setUp(() {
    sorted = HandArrangement.sorted(c('$handA K♦'));
  });

  test('sorted: melds of the lowest way, then the loose cards in order', () {
    expect(texts(sorted), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', 'A♠ 2♥ 3♥ K♦']);
    expect(sorted.deadwoodPoints, 16);
    expect(sorted.ways, hasLength(2));
    expect(sorted.fresh, isNull);
    expect(sorted.cards, unorderedEquals(c('$handA K♦')));
  });

  test('sorted: a hand of melds only has no empty group', () {
    final a = HandArrangement.sorted(c('4♣ 4♥ 4♠ 7♦ 8♦ 9♦'));
    expect(texts(a), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦']);
    expect(a.deadwoodPoints, 0);
  });

  group('withHand', () {
    test('the same cards in another order return the same arrangement', () {
      expect(
        identical(sorted.withHand(c('K♦ $handA').reversed.toList()), sorted),
        isTrue,
      );
    });

    test('a drawn card becomes the last group and nothing else moves', () {
      final drawn = sorted.withHand(c('$handA K♦ Q♣'));
      expect(texts(drawn), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', 'A♠ 2♥ 3♥ K♦', 'Q♣']);
      expect(drawn.fresh, one('Q♣'));
    });

    test('on discard an unmoved drawn card joins the last loose group', () {
      final after = sorted.withHand(c('$handA K♦ Q♣')).withHand(c('$handA Q♣'));
      expect(texts(after), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', 'A♠ 2♥ 3♥ Q♣']);
      expect(after.fresh, isNull);
    });

    test('on discard a moved drawn card stays where it was moved', () {
      final after = sorted
          .withHand(c('$handA K♦ Q♣'))
          .move(one('Q♣'), beside: one('A♠'), after: false)
          .withHand(c('$handA Q♣'));
      expect(texts(after), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', 'Q♣ A♠ 2♥ 3♥']);
      expect(after.fresh, isNull);
    });

    test('on discard a drawn card moved to a new group stays there', () {
      final after = sorted
          .withHand(c('$handA K♦ Q♣'))
          .moveToNewGroup(one('Q♣'))
          .moveToNewGroup(one('A♠'))
          .withHand(c('$handA Q♣'));
      expect(texts(after), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', '2♥ 3♥', 'Q♣', 'A♠']);
    });

    test('on discard a drawn card with only melds besides stays alone', () {
      final melds = HandArrangement.sorted(c('4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦ J♣ J♥ J♠'));
      final after = melds
          .withHand(c('4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦ J♣ J♥ J♠ Q♣'))
          .withHand(c('4♣ 4♥ 4♠ 7♦ 8♦ 9♦ J♣ J♥ J♠ Q♣'));
      expect(texts(melds), ['4♣ 4♥ 4♠', 'J♣ J♥ J♠', '7♦ 8♦ 9♦ 10♦']);
      expect(texts(after), ['4♣ 4♥ 4♠', 'J♣ J♥ J♠', '7♦ 8♦ 9♦', 'Q♣']);
      expect(after.fresh, isNull);
    });

    test('on discard a sorted drawn card stays in its meld', () {
      final drawn = sorted.withHand(c('$handA K♦ J♦')).sortNext();
      expect(texts(drawn), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦ J♦', 'A♠ 2♥ 3♥ K♦']);
      final after = drawn.withHand(c('$handA J♦'));
      expect(texts(after), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦ J♦', 'A♠ 2♥ 3♥']);
      expect(after.fresh, isNull);
    });

    test('discarding the drawn card restores the groups from before', () {
      final after = sorted.withHand(c('$handA K♦ Q♣')).withHand(c('$handA K♦'));
      expect(texts(after), texts(sorted));
      expect(after.fresh, isNull);
    });

    test('a discard that empties a group removes the group', () {
      final a = sorted.moveToNewGroup(one('K♦')).withHand(c(handA));
      expect(texts(a), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', 'A♠ 2♥ 3♥']);
    });

    test('more than one new card is a new hand, sorted', () {
      final a = sorted.withHand(c('2♣ 3♣ 4♣ 9♥ 9♠ 9♣ J♦ Q♠ K♠ A♦'));
      expect(texts(a), ['9♣ 9♥ 9♠', '2♣ 3♣ 4♣', 'A♦ J♦ Q♠ K♠']);
      expect(a.fresh, isNull);
    });
  });

  group('move', () {
    test('a card goes after another and leaves its group', () {
      final a = sorted.move(one('4♥'), beside: one('3♥'), after: true);
      expect(texts(a), ['4♣ 4♠', '7♦ 8♦ 9♦ 10♦', 'A♠ 2♥ 3♥ 4♥ K♦']);
      expect(a.deadwoodPoints, 28);
    });

    test('a card goes before another', () {
      final a = sorted.move(one('K♦'), beside: one('A♠'), after: false);
      expect(texts(a), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', 'K♦ A♠ 2♥ 3♥']);
    });

    test('a card beside itself gives an equal arrangement', () {
      final a = sorted.move(one('2♥'), beside: one('2♥'), after: true);
      expect(a, sorted);
      expect(texts(a), texts(sorted));
    });

    test('moving the only card of a group removes the group', () {
      final drawn = sorted.withHand(c('$handA K♦ Q♣'));
      final a = drawn.move(one('Q♣'), beside: one('K♦'), after: true);
      expect(texts(a), ['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', 'A♠ 2♥ 3♥ K♦ Q♣']);
      expect(a.fresh, one('Q♣'));
    });

    test('a card not in the hand is an error', () {
      expect(
        () => sorted.move(one('Q♣'), beside: one('A♠'), after: true),
        throwsArgumentError,
      );
      expect(
        () => sorted.move(one('A♠'), beside: one('Q♣'), after: true),
        throwsArgumentError,
      );
      expect(() => sorted.moveToNewGroup(one('Q♣')), throwsArgumentError);
    });

    test('moveToNewGroup puts the card in a new last group', () {
      final a = sorted.moveToNewGroup(one('7♦'));
      expect(texts(a), ['4♣ 4♥ 4♠', '8♦ 9♦ 10♦', 'A♠ 2♥ 3♥ K♦', '7♦']);
    });
  });

  group('sortNext', () {
    test('goes through the ways and starts over', () {
      final hearts = sorted.sortNext();
      expect(
        texts(hearts).take(2),
        unorderedEquals(['2♥ 3♥ 4♥', '7♦ 8♦ 9♦ 10♦']),
      );
      expect(texts(hearts).last, 'A♠ 4♣ 4♠ K♦');
      expect(hearts.deadwoodPoints, 19);
      expect(texts(hearts.sortNext()), texts(sorted));
    });

    test('the melds of a way in another order count as that way', () {
      final swapped = HandArrangement.sorted(c('$handA K♦'))
          .moveToNewGroup(one('4♣'))
          .moveToNewGroup(one('4♥'))
          .moveToNewGroup(one('4♠'))
          .move(one('4♥'), beside: one('4♣'), after: true)
          .move(one('4♠'), beside: one('4♥'), after: true)
          .move(one('A♠'), beside: one('4♣'), after: false)
          .move(one('2♥'), beside: one('A♠'), after: true)
          .move(one('3♥'), beside: one('2♥'), after: true)
          .move(one('K♦'), beside: one('3♥'), after: true);
      expect(texts(swapped), ['7♦ 8♦ 9♦ 10♦', 'A♠ 2♥ 3♥ K♦ 4♣ 4♥ 4♠']);
      // Not a way: the 4s are loose. Sorting gives the first way.
      expect(texts(swapped.sortNext()), texts(sorted));
      final reordered = swapped
          .moveToNewGroup(one('4♣'))
          .moveToNewGroup(one('4♥'))
          .move(one('4♥'), beside: one('4♣'), after: true)
          .move(one('4♠'), beside: one('4♥'), after: true);
      expect(texts(reordered), ['7♦ 8♦ 9♦ 10♦', 'A♠ 2♥ 3♥ K♦', '4♣ 4♥ 4♠']);
      expect(texts(reordered.sortNext()).last, 'A♠ 4♣ 4♠ K♦');
    });

    test('from a hand changed by hand it gives the first way', () {
      final changed = sorted.sortNext().move(
        one('K♦'),
        beside: one('A♠'),
        after: false,
      );
      expect(texts(changed.sortNext()), texts(sorted));
    });

    test('the drawn card stays fresh', () {
      final drawn = sorted.withHand(c('$handA K♦ Q♣')).sortNext();
      expect(drawn.fresh, one('Q♣'));
      expect(drawn.groups.last, contains(one('Q♣')));
    });
  });

  test('random draws, moves, sorts and discards keep exactly the hand', () {
    for (var seed = 1; seed <= 200; seed++) {
      final random = Random(seed);
      final deck = fullDeck()..shuffle(random);
      var hand = deck.sublist(0, 10);
      var next = 10;
      var a = HandArrangement.sorted(hand);

      void check(String step) {
        final reason = 'seed $seed, $step: ${texts(a)}';
        expect(a.cards, unorderedEquals(hand), reason: reason);
        expect(a.cards.toSet(), hasLength(hand.length), reason: reason);
        expect(a.groups.every((g) => g.isNotEmpty), isTrue, reason: reason);
      }

      check('start');
      for (var turn = 0; turn < 8; turn++) {
        hand = [...hand, deck[next++]];
        a = a.withHand(hand);
        check('draw');
        for (var i = random.nextInt(5); i > 0; i--) {
          final card = hand[random.nextInt(hand.length)];
          switch (random.nextInt(3)) {
            case 0:
              a = a.move(
                card,
                beside: hand[random.nextInt(hand.length)],
                after: random.nextBool(),
              );
              check('move');
            case 1:
              a = a.moveToNewGroup(card);
              check('new group');
            default:
              a = a.sortNext();
              check('sort');
          }
        }
        hand = [...hand]..removeAt(random.nextInt(hand.length));
        a = a.withHand(hand);
        check('discard');
        expect(a.fresh, isNull);
      }
    }
  });
}
