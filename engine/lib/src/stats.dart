import 'dart:math';

/// Wilson score interval for [wins] out of [n] trials, at normal quantile [z]
/// (1.96 = 95%). With no trials the interval is the whole range.
({double lo, double hi}) wilson(int wins, int n, {double z = 1.96}) {
  if (n <= 0) return (lo: 0.0, hi: 1.0);
  final p = wins / n;
  final z2 = z * z;
  final denom = 1 + z2 / n;
  final centre = p + z2 / (2 * n);
  final margin = z * sqrt(p * (1 - p) / n + z2 / (4 * n * n));
  return (
    lo: max(0.0, (centre - margin) / denom),
    hi: min(1.0, (centre + margin) / denom),
  );
}
