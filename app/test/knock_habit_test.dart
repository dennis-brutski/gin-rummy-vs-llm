import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/knock_habit.dart';
import 'package:gin_app/src/game/review_store.dart';

import 'support/fake_review_run.dart';

const _late = (4, 'discard 7♦', 'knock, discarding K♦', 0.50, 0.60);
const _early = (4, 'knock, discarding K♦', 'discard 7♦', 0.50, 0.60);
const _other = (4, 'discard 7♦', 'discard K♦', 0.50, 0.60);

typedef _Move = (int, String, String, double, double);

/// A game of one reviewed hand with [costly].
List<StoredReview> _game(List<_Move> costly, {bool tips = false}) => [
  (seed: 1, handNo: 1, tips: tips, review: reviewWith(costly: costly)),
];

/// [count] games of one hand with [costly].
List<List<StoredReview>> _games(
  int count,
  List<_Move> costly, {
  bool tips = false,
}) => [for (var i = 0; i < count; i++) _game(costly, tips: tips)];

void main() {
  test('8 late knocks in 10 games are a habit, 7 are not', () {
    final habit = knockHabit([
      ..._games(8, [_late]),
      ..._games(2, [_other]),
    ])!;
    expect((habit.timing, habit.times, habit.games), (KnockTiming.late, 8, 10));
    expect(habit.perGame, closeTo(0.08, 1e-9));
    expect(
      knockHabit([
        ..._games(7, [_late]),
        ..._games(3, [_other]),
      ]),
      isNull,
    );
  });

  test('a knock with a better discard is early', () {
    final habit = knockHabit([
      ..._games(4, [_early, _early]),
      ..._games(6, []),
    ])!;
    expect(
      (habit.timing, habit.times, habit.games),
      (KnockTiming.early, 8, 10),
    );
  });

  test('9 games are too few', () {
    expect(knockHabit(_games(9, [_late, _late])), isNull);
    // A game without a review does not count.
    expect(knockHabit([..._games(9, [_late, _late]), []]), isNull);
  });

  test('late and early about as often is no habit', () {
    expect(
      knockHabit([
        ..._games(9, [_late]),
        ..._games(4, [_early]),
      ]),
      isNull,
    );
    // 3 times as often is enough.
    expect(
      knockHabit([
        ..._games(9, [_late]),
        ..._games(3, [_early]),
      ])?.times,
      9,
    );
  });

  test('hands with tips do not count', () {
    expect(knockHabit(_games(10, [_late], tips: true)), isNull);
    final habit = knockHabit([
      ..._games(5, [_early, _early], tips: true),
      for (final game in _games(10, [_late]))
        [
          ...game,
          ..._game([_early, _early], tips: true),
        ],
    ])!;
    expect(
      (habit.timing, habit.times, habit.games),
      (KnockTiming.late, 10, 10),
    );
  });

  test('only the last 20 games count', () {
    expect(
      knockHabit([
        ..._games(8, [_late]),
        ..._games(20, []),
      ]),
      isNull,
    );
    final habit = knockHabit([
      ..._games(30, [_early]),
      ..._games(20, [_late]),
    ])!;
    expect(
      (habit.timing, habit.times, habit.games),
      (KnockTiming.late, 20, 20),
    );
  });
}
