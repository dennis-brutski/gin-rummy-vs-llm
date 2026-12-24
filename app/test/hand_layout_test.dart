import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_app/src/ui/hand_layout.dart';
import 'package:gin_engine/gin_engine.dart';

List<List<Card>> _groups(List<String> groups) => [
  for (final g in groups) Card.parseAll(g),
];

/// The cards of [row] in [layout], in order.
List<({Card card, int row, double x})> _row(HandLayout layout, int row) => [
  for (final c in layout.cards)
    if (c.row == row) c,
];

/// The visible width of each covered card: the distance to the next card in
/// its row.
List<double> _strips(HandLayout layout) => [
  for (final row in [0, 1])
    for (final (i, c) in _row(layout, row).indexed.skip(1))
      c.x - _row(layout, row)[i - 1].x,
];

void main() {
  test('groups of 3, 3 and 5: rows of 6 and 5, strips at least 48', () {
    final layout = layoutHand(
      _groups(['4♣ 4♥ 4♠', '7♦ 8♦ 9♦', 'A♠ 2♥ 3♥ J♣ K♦']),
      width: 358,
      cardWidth: 72,
    );
    expect(_row(layout, 0), hasLength(6));
    expect(_row(layout, 1), hasLength(5));
    expect(_strips(layout), everyElement(greaterThanOrEqualTo(48)));
  });

  test('groups of 3, 4 and 4: rows of 7 and 4, no meld split', () {
    final groups = _groups(['4♣ 4♥ 4♠', '7♦ 8♦ 9♦ 10♦', '5♣ 6♣ 7♣ 8♣']);
    final layout = layoutHand(groups, width: 358, cardWidth: 72);
    expect(_row(layout, 0), hasLength(7));
    expect(_row(layout, 1), hasLength(4));
    for (final g in groups) {
      final rows = {
        for (final c in layout.cards)
          if (g.contains(c.card)) c.row,
      };
      expect(rows, hasLength(1), reason: '$g is split');
    }
    expect(_strips(layout), everyElement(greaterThanOrEqualTo(45)));
  });

  test('one loose group of 11: rows of 6 and 5', () {
    final layout = layoutHand(
      _groups(['A♠ 2♥ 4♣ 5♦ 6♠ 8♥ 9♣ 10♦ J♠ Q♥ K♣']),
      width: 358,
      cardWidth: 72,
    );
    expect(_row(layout, 0), hasLength(6));
    expect(_row(layout, 1), hasLength(5));
  });

  test('up to 6 cards make one row', () {
    final layout = layoutHand(
      _groups(['4♣ 4♥ 4♠', 'A♠ 2♥ K♦']),
      width: 358,
      cardWidth: 72,
    );
    expect(layout.cards.map((c) => c.row).toSet(), {0});
    expect(layout.labels, hasLength(2));
  });

  test('cards keep their order and each group has a label per row', () {
    final groups = _groups(['A♠ 2♥ 4♣ 5♦ 6♠ 8♥ 9♣ 10♦ J♠ Q♥ K♣']);
    final layout = layoutHand(groups, width: 358, cardWidth: 72);
    expect(layout.cards.map((c) => c.card), groups.single);
    expect(layout.labels.map((l) => (l.group, l.row)), [(0, 0), (0, 1)]);
    for (final l in layout.labels) {
      expect(l.x, 0);
      expect(l.width, greaterThan(0));
      expect(l.x + l.width, lessThanOrEqualTo(358));
    }
  });

  test('every sorted hand of 10 or 11 cards fits the width', () {
    for (var seed = 1; seed <= 200; seed++) {
      final s = newGame(seed);
      for (final hand in [
        s.hands[0],
        [...s.hands[0], s.stock.last],
      ]) {
        final groups = HandArrangement.sorted(hand).groups;
        for (final width in [358.0, 328.0]) {
          final layout = layoutHand(groups, width: width, cardWidth: 72);
          expect(layout.cards, hasLength(hand.length));
          for (final c in layout.cards) {
            expect(c.x, greaterThanOrEqualTo(0), reason: 'seed $seed');
            expect(
              c.x + 72,
              lessThanOrEqualTo(width + 1e-9),
              reason: 'seed $seed',
            );
          }
        }
      }
    }
  });

  test('one row can start at the left', () {
    final layout = layoutHand(
      _groups(['6♣ 6♦ 6♠', '3♠ 5♣']),
      width: 818,
      cardWidth: 62,
      oneRow: true,
      centred: false,
    );
    expect(layout.rows, 1);
    expect(layout.cards.first.x, 0);
    expect(layout.labels.first.x, 0);
  });

  group('one row', () {
    const eleven = 'A♠ 2♥ 4♣ 5♦ 6♠ 8♥ 9♣ 10♦ J♠ Q♥ K♣';
    const ten = 'A♠ 2♥ 4♣ 5♦ 6♠ 8♥ 9♣ 10♦ J♠ Q♥';
    for (final (name, groups) in [
      ('10 cards in one group', [ten]),
      ('11 cards in one group', [eleven]),
      ('10 cards in four groups', ['6♣ 6♦ 6♠', '7♦ 7♥ 7♠', '3♠ 5♣ 9♦', '2♠']),
      (
        '11 cards in four groups',
        ['6♣ 6♦ 6♠', '7♦ 7♥ 7♠', '3♠ 5♣ 9♦ 9♠', '2♠'],
      ),
    ]) {
      for (final width in [818.0, 358.0]) {
        test('$name, $width wide', () {
          final hand = _groups(groups);
          final flat = hand.expand((g) => g).toList();
          final layout = layoutHand(
            hand,
            width: width,
            cardWidth: 72,
            oneRow: true,
          );
          expect(layout.rows, 1);
          expect(layout.cards.map((c) => c.card), flat);
          expect(layout.labels.map((l) => (l.group, l.row)), [
            for (var g = 0; g < hand.length; g++) (g, 0),
          ]);

          // Centred, and inside the width.
          final left = layout.cards.first.x;
          final right = layout.cards.last.x + 72;
          expect(left, greaterThanOrEqualTo(-1e-9));
          expect(left, closeTo(width - right, 1e-9));
          expect(layout.labels.first.x, left);
          expect(
            layout.labels.last.x + layout.labels.last.width,
            closeTo(right, 1e-9),
          );

          // Cards of a group are evenly apart, groups 12 to 26 more.
          final step = layout.cards[1].x - left;
          expect(step, width == 818 ? closeTo(56, 1e-9) : lessThan(56));
          final starts = {for (final g in hand) g.first};
          for (var i = 1; i < flat.length; i++) {
            final apart = layout.cards[i].x - layout.cards[i - 1].x - step;
            expect(
              apart,
              starts.contains(flat[i])
                  ? closeTo(width == 818 ? 26 : 12, 1e-9)
                  : closeTo(0, 1e-9),
            );
          }
        });
      }
    }
  });
}
