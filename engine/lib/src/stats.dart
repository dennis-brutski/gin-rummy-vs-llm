import 'dart:math';

/// Wilson score interval for [wins] out of [n] trials, at normal quantile [z]
/// (1.96 = 95%). With no trials the interval is the whole range. A trial can be
/// a part of a win.
({double lo, double hi}) wilson(num wins, int n, {double z = 1.96}) {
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

/// 95% interval for side A's share of the games when every deal is played
/// twice with the seats swapped. [shares] has A's share of the two games of
/// each deal: 0, 0.5 or 1. The games of a deal are not independent, so the
/// deals are counted, not the games.
///
/// Mean ± 1.96 standard errors, cut to 0–1. With fewer than two deals, or if
/// all are alike, that says nothing: then [wilson] with a trial per deal.
({double lo, double hi}) dealInterval(List<double> shares) {
  final n = shares.length;
  final sum = shares.fold(0.0, (a, b) => a + b);
  if (n < 2 || shares.every((share) => share == shares.first)) {
    return wilson(sum, n);
  }
  final mean = sum / n;
  final squares = shares.fold(0.0, (a, x) => a + (x - mean) * (x - mean));
  final margin = 1.96 * sqrt(squares / (n - 1) / n);
  return (lo: max(0.0, mean - margin), hi: min(1.0, mean + margin));
}
