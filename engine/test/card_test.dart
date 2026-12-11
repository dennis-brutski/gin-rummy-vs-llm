import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

void main() {
  test('points', () {
    expect(Card.parse('A♠').points, 1);
    expect(Card.parse('10♦').points, 10);
    expect(Card.parse('K♥').points, 10);
    expect(Card.parse('7♣').points, 7);
  });

  test('parse and print round-trip for the whole deck', () {
    for (final c in fullDeck()) {
      expect(Card.parse(c.toString()), c);
    }
  });

  test(
    'deck has 52 distinct cards',
    () => expect(fullDeck().toSet().length, 52),
  );

  test(
    'parseAll',
    () => expect(Card.parseAll('7♠ 8♠ 9♠'), [
      Card(7, Suit.spades),
      Card(8, Suit.spades),
      Card(9, Suit.spades),
    ]),
  );

  test(
    'parse rejects garbage',
    () => expect(() => Card.parse('1X'), throwsFormatException),
  );
}
