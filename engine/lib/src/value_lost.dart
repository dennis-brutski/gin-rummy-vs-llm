import 'dart:convert';

import 'actions.dart';
import 'game.dart';
import 'positions.dart';

/// The highest of [values] minus the value of [played], in points.
///
/// Throws an [ArgumentError] if [played] has no value.
double valueLost(Map<String, num> values, String played) {
  final value = values[played];
  if (value == null) {
    throw ArgumentError.value(played, 'played', 'has no value');
  }
  return values.values.reduce((a, b) => a > b ? a : b) - value.toDouble();
}

/// What a decision is about, for reporting value lost by kind.
enum DecisionKind {
  draw('draw'),
  discard('discard'),
  knockOrGin('knock or gin');

  const DecisionKind(this.label);

  /// The kind's name in [valueLostLine].
  final String label;
}

/// The kind of a decision in [phase] with [legal] moves: [DecisionKind.knockOrGin]
/// if a knock or gin is among them, else [DecisionKind.draw] in the upcard and
/// draw phases, else [DecisionKind.discard].
DecisionKind decisionKindOf(Phase phase, List<Action> legal) {
  if (offersKnockOrGin(legal)) return DecisionKind.knockOrGin;
  return phase == Phase.upcard || phase == Phase.draw
      ? DecisionKind.draw
      : DecisionKind.discard;
}

/// [player]'s mean value lost over [lost], then by kind with counts, a kind
/// without positions left out:
/// `greedy: value lost 3.41 over 2000 positions | draw 1.20 (812) | …`.
String valueLostLine(String player, List<(DecisionKind, double)> lost) {
  String mean(Iterable<double> xs) => xs.isEmpty
      ? '0.00'
      : (xs.reduce((a, b) => a + b) / xs.length).toStringAsFixed(2);
  final parts = [
    '$player: value lost ${mean(lost.map((l) => l.$2))} '
        'over ${lost.length} positions',
    for (final kind in DecisionKind.values)
      if (lost.where((l) => l.$1 == kind).toList() case final of
          when of.isNotEmpty)
        '${kind.label} ${mean(of.map((l) => l.$2))} (${of.length})',
  ];
  return parts.join(' | ');
}

/// The decoded lines of a position file at [path] with lines [texts], blank
/// lines skipped.
///
/// Throws a [FormatException] naming the line for a line that is not a JSON
/// object or has no Teacher `values`.
List<Map<String, Object?>> labelledPositionsFrom(
  String path,
  List<String> texts,
) {
  final lines = <Map<String, Object?>>[];
  for (final (i, text) in texts.indexed) {
    if (text.trim().isEmpty) continue;
    final Object? line;
    try {
      line = jsonDecode(text);
    } on FormatException {
      throw FormatException('$path line ${i + 1}: not JSON');
    }
    if (line is! Map<String, Object?>) {
      throw FormatException('$path line ${i + 1}: not a JSON object');
    }
    if (line['values'] is! Map) {
      throw FormatException(
        '$path line ${i + 1}: no Teacher values; '
        'write the file with positions.dart --teacher',
      );
    }
    lines.add(line);
  }
  return lines;
}

/// The legal moves of a position line, in its order.
List<Action> legalOf(Map<String, Object?> line) => [
  for (final id in line['legal']! as List) actionFromId(id as String),
];

/// The Teacher's value of every legal move of a position line, by action id.
Map<String, num> valuesOf(Map<String, Object?> line) => {
  for (final MapEntry(:key, :value) in (line['values']! as Map).entries)
    key as String: value as num,
};
