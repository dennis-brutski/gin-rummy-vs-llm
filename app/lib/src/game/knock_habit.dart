import 'dart:math' as math;

import 'package:gin_engine/gin_engine.dart';

import 'review_store.dart';

/// When a player often knocks at the wrong time: too late or too early.
enum KnockTiming { late, early }

/// The habit in the last 20 of [games], each the reviews of one finished game,
/// oldest first; null when it is not clear.
///
/// Hands with tips do not count, and neither does a game without another hand.
/// `perGame` is the chance to win that these moves cost, per game.
({KnockTiming timing, int times, int games, double perGame})? knockHabit(
  List<List<StoredReview>> games,
) {
  final played = [
    for (final game in games)
      if (game.any((r) => !r.tips)) game.where((r) => !r.tips),
  ];
  final last = played.skip(math.max(0, played.length - 20)).toList();
  if (last.length < 10) return null;

  final costs = {for (final timing in KnockTiming.values) timing: <double>[]};
  for (final move in last.expand((g) => g).expand((r) => r.review.costly)) {
    final timing = switch ((move.played, move.better)) {
      (Discard(), Knock()) => KnockTiming.late,
      (Knock(), Discard()) => KnockTiming.early,
      _ => null,
    };
    if (timing != null) {
      costs[timing]!.add(move.chanceBetter - move.chancePlayed);
    }
  }
  final MapEntry(key: timing, value: cost) = costs.entries.reduce(
    (a, b) => b.value.length > a.value.length ? b : a,
  );
  final others = costs.values.fold(0, (sum, c) => sum + c.length) - cost.length;
  if (cost.length < 8 || cost.length < 3 * others) return null;
  return (
    timing: timing,
    times: cost.length,
    games: last.length,
    perGame: cost.fold(0.0, (sum, c) => sum + c) / last.length,
  );
}
