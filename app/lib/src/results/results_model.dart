import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

/// Every finished game between two players; [a] and [b] are sorted by name.
///
/// Seconds and rates cover a side's logged decisions and are 0 for a side
/// without any (the human, the Bot). "Illegal" is a decision whose first
/// answer was not a legal move.
class PairResult {
  const PairResult({
    required this.a,
    required this.b,
    required this.games,
    required this.winsA,
    required this.winsB,
    required this.ciA,
    required this.meanSecA,
    required this.p95SecA,
    required this.meanSecB,
    required this.p95SecB,
    required this.illegalRateA,
    required this.fallbackRateA,
    required this.illegalRateB,
    required this.fallbackRateB,
  });

  final String a;
  final String b;
  final int games;
  final int winsA;
  final int winsB;

  /// The 95% Wilson interval of [a]'s win rate.
  final (double, double) ciA;
  final double meanSecA;
  final double p95SecA;
  final double meanSecB;
  final double p95SecB;
  final double illegalRateA;
  final double fallbackRateA;
  final double illegalRateB;
  final double fallbackRateB;
}

/// One [PairResult] per pair of players in the decision log's [records], in
/// order of first appearance. Only finished games (those with a [LoggedGame])
/// count, with their decisions.
List<PairResult> summarize(Iterable<LogRecord> records) {
  final games = <LoggedGame>[];
  final decisions = <String, List<LoggedDecision>>{};
  for (final record in records) {
    switch (record) {
      case LoggedGame():
        games.add(record);
      case LoggedDecision():
        decisions.putIfAbsent(record.gameId, () => []).add(record);
    }
  }

  final pairs = <(String, String), (_Side, _Side)>{};
  for (final game in games) {
    final [p0, p1] = game.players;
    // The seat of the side whose name sorts first.
    final seatA = p0.compareTo(p1) <= 0 ? 0 : 1;
    final (a, b) = pairs.putIfAbsent((
      game.players[seatA],
      game.players[1 - seatA],
    ), () => (_Side(), _Side()));
    for (final (side, seat) in [(a, seatA), (b, 1 - seatA)]) {
      side.games++;
      if (game.winner == seat) side.wins++;
      for (final d in decisions[game.gameId] ?? const <LoggedDecision>[]) {
        if (d.seat == seat) side.outcomes.add(d.outcome);
      }
    }
  }

  return [
    for (final MapEntry(key: (nameA, nameB), value: (a, b)) in pairs.entries)
      _result(nameA, a, nameB, b),
  ];
}

PairResult _result(String nameA, _Side a, String nameB, _Side b) {
  final movesA = MoveStats(a.outcomes);
  final movesB = MoveStats(b.outcomes);
  return PairResult(
    a: nameA,
    b: nameB,
    games: a.games,
    winsA: a.wins,
    winsB: b.wins,
    ciA: winInterval(a.wins, a.games),
    meanSecA: movesA.meanSeconds,
    p95SecA: movesA.p95Seconds,
    meanSecB: movesB.meanSeconds,
    p95SecB: movesB.p95Seconds,
    illegalRateA: movesA.illegalRate,
    fallbackRateA: movesA.fallbackRate,
    illegalRateB: movesB.illegalRate,
    fallbackRateB: movesB.fallbackRate,
  );
}

/// What one side of a pair did over all its games.
class _Side {
  int games = 0;
  int wins = 0;
  final outcomes = <DecisionOutcome>[];
}

/// The 95% Wilson interval `(lo, hi)` of [wins] out of [games].
(double, double) winInterval(int wins, int games) {
  final ci = wilson(wins, games);
  return (ci.lo, ci.hi);
}
