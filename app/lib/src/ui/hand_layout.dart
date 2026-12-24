import 'dart:math' as math;

import 'package:gin_engine/gin_engine.dart';

/// Where each card of a hand and each group label go: at most two rows,
/// x from the left edge of the hand.
final class HandLayout {
  const HandLayout({required this.cards, required this.labels});

  /// Every card in the order of the groups.
  final List<({Card card, int row, double x})> cards;

  /// One label per group and row it is in.
  final List<({int group, int row, double x, double width})> labels;

  /// The number of rows: 1 or 2 (0 for no cards).
  int get rows => cards.isEmpty ? 0 : cards.last.row + 1;
}

/// The positions of [groups] in a hand [width] wide with cards [cardWidth]
/// wide.
///
/// Up to 6 cards make one row, more make two of at most 7 each. The break
/// costs the larger row, plus 3 inside a loose group or 10 inside a meld; on
/// a tie, row 1 takes more cards.
///
/// With [oneRow], all cards make one row, centred in the [width] or, without
/// [centred], from its left edge.
HandLayout layoutHand(
  List<List<Card>> groups, {
  required double width,
  required double cardWidth,
  bool oneRow = false,
  bool centred = true,
}) {
  final flat = [
    for (final (gi, g) in groups.indexed)
      for (final card in g) (card: card, group: gi),
  ];
  final n = flat.length;
  var cut = n;
  if (n > 6 && !oneRow) {
    var best = double.infinity;
    for (var k = math.max(1, n - 7); k <= math.min(7, n - 1); k++) {
      final group = flat[k].group;
      final edge = flat[k - 1].group != group;
      final cost =
          math.max(k, n - k) +
          (edge
              ? 0
              : isMeld(groups[group])
              ? 10
              : 3);
      if (cost <= best) {
        best = cost.toDouble();
        cut = k;
      }
    }
  }

  final maxStep = cardWidth * 56 / 72;
  final cards = <({Card card, int row, double x})>[];
  final labels = <({int group, int row, double x, double width})>[];
  for (final (r, row) in [flat.sublist(0, cut), flat.sublist(cut)].indexed) {
    if (row.isEmpty) continue;
    var breaks = 0;
    for (var i = 1; i < row.length; i++) {
      if (row[i].group != row[i - 1].group) breaks++;
    }
    final gap = breaks == 0
        ? 0.0
        : ((width - cardWidth - (row.length - 1) * maxStep) / breaks).clamp(
            12.0,
            26.0,
          );
    final step = row.length < 2
        ? 0.0
        : math.min(
            maxStep,
            (width - cardWidth - gap * breaks) / (row.length - 1),
          );
    final used = cardWidth + (row.length - 1) * step + breaks * gap;
    var x = oneRow && centred ? (width - used) / 2 : 0.0;
    var labelX = x;
    for (var i = 0; i < row.length; i++) {
      final starts = i == 0 || row[i].group != row[i - 1].group;
      if (i > 0) x += step + (starts ? gap : 0);
      if (starts) labelX = x;
      cards.add((card: row[i].card, row: r, x: x));
      final last = i == row.length - 1;
      if (last || row[i + 1].group != row[i].group) {
        final end = last ? x + cardWidth : x + step + gap - 5;
        labels.add((
          group: row[i].group,
          row: r,
          x: labelX,
          width: end - labelX,
        ));
      }
    }
  }
  return HandLayout(cards: cards, labels: labels);
}
