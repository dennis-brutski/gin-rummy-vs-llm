import 'package:gin_engine/gin_engine.dart';

/// How a decision came about: whether the model's first answer was a legal
/// move, whether the fallback decided, and how long it took.
final class DecisionOutcome {
  const DecisionOutcome({
    this.illegal = false,
    this.fallback = false,
    this.seconds,
  });

  /// The outcome of a live decision. A bot's or a human's is not illegal and
  /// not a fallback, and untimed unless its meta has a time.
  factory DecisionOutcome.of(Decision d) => DecisionOutcome.fromFields(d.meta);

  /// The outcome in a decision's meta or in its line of the decision log,
  /// which hold it under the same keys.
  factory DecisionOutcome.fromFields(Map<String, Object?> fields) =>
      DecisionOutcome(
        illegal: fields['valid'] == false,
        fallback: fields['fallback'] == true,
        seconds: switch (fields['latency_ms']) {
          {'total': final num ms} => ms / 1000,
          _ => null,
        },
      );

  /// The first answer was not a legal move.
  final bool illegal;

  /// No answer was a legal move, so the fallback decided.
  final bool fallback;

  /// Null when the decision was not timed.
  final double? seconds;
}

/// Counts, rates and speed over any number of decisions; all 0 without any.
final class MoveStats {
  MoveStats(Iterable<DecisionOutcome> outcomes)
    : _outcomes = List.unmodifiable(outcomes);

  final List<DecisionOutcome> _outcomes;

  /// The seconds of the timed moves, sorted.
  late final List<double> _seconds = [for (final o in _outcomes) ?o.seconds]
    ..sort();

  int get moves => _outcomes.length;

  /// How many of the moves were timed.
  int get timed => _seconds.length;
  late final int illegal = _outcomes.where((o) => o.illegal).length;
  late final int fallbacks = _outcomes.where((o) => o.fallback).length;

  double get illegalRate => _rate(illegal);
  double get fallbackRate => _rate(fallbacks);

  /// Over the timed moves only.
  double get meanSeconds =>
      _seconds.isEmpty ? 0 : _seconds.reduce((a, b) => a + b) / _seconds.length;

  /// The nearest-rank 95th percentile, over the timed moves only.
  double get p95Seconds =>
      _seconds.isEmpty ? 0 : _seconds[(0.95 * _seconds.length).ceil() - 1];

  double _rate(int n) => moves == 0 ? 0 : n / moves;
}

/// Whether [seat] won the game in [record] by its own moves: none of its
/// [outcomes] in that game was a fallback.
bool countsAsWin(
  GameRecord record,
  int seat,
  Iterable<DecisionOutcome> outcomes,
) => record.winner == seat && !outcomes.any((o) => o.fallback);
