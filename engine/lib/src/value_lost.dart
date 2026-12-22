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
