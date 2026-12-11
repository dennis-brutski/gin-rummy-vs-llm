import 'package:gin_engine/gin_engine.dart';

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

/// One [PairResult] per pair of players in the decision log's [lines], in
/// order of first appearance. Only finished games (those with a `game` line)
/// count, with their decisions.
List<PairResult> summarize(Iterable<Map<String, Object?>> lines) {
  final games = <String, ({List<String> players, int? winner})>{};
  final decisions = <String, List<Map<String, Object?>>>{};
  for (final line in lines) {
    switch (line) {
      case {
        'type': 'game',
        'game_id': final String id,
        'players': [final String p0, final String p1],
      }:
        games[id] = (players: [p0, p1], winner: line['winner'] as int?);
      case {'type': 'decision', 'game_id': final String id}:
        decisions.putIfAbsent(id, () => []).add(line);
    }
  }

  final pairs = <(String, String), (_Side, _Side)>{};
  for (final MapEntry(key: id, value: game) in games.entries) {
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
      for (final d in decisions[id] ?? const <Map<String, Object?>>[]) {
        if (d['seat'] == seat) side.add(d);
      }
    }
  }

  return [
    for (final MapEntry(key: (nameA, nameB), value: (a, b)) in pairs.entries)
      PairResult(
        a: nameA,
        b: nameB,
        games: a.games,
        winsA: a.wins,
        winsB: b.wins,
        ciA: winInterval(a.wins, a.games),
        meanSecA: _mean(a.seconds),
        p95SecA: _p95(a.seconds),
        meanSecB: _mean(b.seconds),
        p95SecB: _p95(b.seconds),
        illegalRateA: a.rate(a.illegal),
        fallbackRateA: a.rate(a.fallbacks),
        illegalRateB: b.rate(b.illegal),
        fallbackRateB: b.rate(b.fallbacks),
      ),
  ];
}

/// What one side of a pair did over all its games.
class _Side {
  int games = 0;
  int wins = 0;
  int moves = 0;
  int illegal = 0;
  int fallbacks = 0;
  final seconds = <double>[];

  void add(Map<String, Object?> decision) {
    moves++;
    if (decision['valid'] == false) illegal++;
    if (decision['fallback'] == true) fallbacks++;
    if (decision['latency_ms'] case {'total': final num ms}) {
      seconds.add(ms / 1000);
    }
  }

  double rate(int n) => moves == 0 ? 0 : n / moves;
}

/// The 95% Wilson interval `(lo, hi)` of [wins] out of [games].
(double, double) winInterval(int wins, int games) {
  final ci = wilson(wins, games);
  return (ci.lo, ci.hi);
}

double _mean(List<double> xs) =>
    xs.isEmpty ? 0 : xs.reduce((a, b) => a + b) / xs.length;

/// The nearest-rank 95th percentile.
double _p95(List<double> xs) {
  if (xs.isEmpty) return 0;
  final sorted = [...xs]..sort();
  return sorted[(0.95 * sorted.length).ceil() - 1];
}
