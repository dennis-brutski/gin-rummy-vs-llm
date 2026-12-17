import 'package:gin_engine/src/win_chances.dart';
import 'package:test/test.dart';

void main() {
  group('from the checked-in counts', () {
    final table = WinChances.careful;
    int at(int mine, int theirs, {required bool dealing}) =>
        table.steps(mine: mine, theirs: theirs, dealing: dealing);

    test('the chances of both players add up to 1', () {
      for (var a = 0; a < 100; a++) {
        for (var b = 0; b < 100; b++) {
          for (final dealing in [true, false]) {
            final mine = at(a, b, dealing: dealing);
            expect(mine, inInclusiveRange(0, WinChances.certain));
            expect(
              mine + at(b, a, dealing: !dealing),
              WinChances.certain,
              reason: '$a-$b, dealing: $dealing',
            );
          }
        }
      }
    });

    test('a point more never hurts the player who has it', () {
      for (var a = 0; a < 100; a++) {
        for (var b = 0; b < 100; b++) {
          for (final dealing in [true, false]) {
            final now = at(a, b, dealing: dealing);
            final reason = '$a-$b, dealing: $dealing';
            expect(
              at(a + 1, b, dealing: dealing),
              greaterThanOrEqualTo(now),
              reason: reason,
            );
            expect(
              at(a, b + 1, dealing: dealing),
              lessThanOrEqualTo(now),
              reason: reason,
            );
          }
        }
      }
    });

    test('at equal scores dealing and not dealing average 50%', () {
      for (var a = 0; a < 100; a++) {
        expect(
          at(a, a, dealing: true) + at(a, a, dealing: false),
          WinChances.certain,
          reason: '$a-$a',
        );
      }
    });

    test('is kept', () => expect(WinChances.careful, same(table)));
  });

  group('from small counts', () {
    // Of 10 hands the dealer wins 5 with 10 points, the other seat 3 with 10,
    // and 2 are drawn.
    final table = WinChances(const {-10: 3, 0: 2, 10: 5});

    void expectChance(
      int mine,
      int theirs, {
      required double dealing,
      required double not,
    }) {
      int steps(double chance) => (chance * WinChances.certain).round();
      expect(
        (
          table.steps(mine: mine, theirs: theirs, dealing: true),
          table.steps(mine: mine, theirs: theirs, dealing: false),
        ),
        (steps(dealing), steps(not)),
        reason: '$mine-$theirs',
      );
    }

    test('a player with 100 has won', () {
      expectChance(100, 99, dealing: 1, not: 1);
      expectChance(99, 100, dealing: 0, not: 0);
      expectChance(120, 0, dealing: 1, not: 1);
    });

    test('at 90-90 any won hand wins the game', () {
      // Dealing D = 0.5 + 0.2 N, not dealing N = 0.3 + 0.2 D:
      // D = 0.56 / 0.96 = 7/12.
      expectChance(90, 90, dealing: 7 / 12, not: 5 / 12);
      expectChance(95, 92, dealing: 7 / 12, not: 5 / 12);
    });

    test('at 90-80 the player behind must win a hand first', () {
      // Losing a hand leads to 90-90, with the other dealer.
      // Dealing D = 0.5 + 0.3 * 5/12 + 0.2 N = 0.625 + 0.2 N,
      // not dealing N = 0.3 + 0.5 * 7/12 + 0.2 D = 71/120 + 0.2 D:
      // D = (0.625 + 71/600) / 0.96 = 223/288,
      // N = 71/120 + 223/1440 = 215/288.
      expectChance(90, 80, dealing: 223 / 288, not: 215 / 288);
      // The same for the player behind.
      expectChance(80, 90, dealing: 73 / 288, not: 65 / 288);
    });
  });

  test('counts without a won hand are an error', () {
    expect(() => WinChances(const {}), throwsArgumentError);
    expect(() => WinChances(const {0: 5}), throwsArgumentError);
  });
}
