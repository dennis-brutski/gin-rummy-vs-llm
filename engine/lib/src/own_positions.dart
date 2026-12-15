import 'actions.dart';
import 'game.dart';
import 'positions.dart';

/// The position of a `type: decision` record of the decision log, and its
/// legal actions: the state `positionJson` takes for the position line that
/// `label.dart` reads.
///
/// Throws a [FormatException] if the record lacks a needed field or its
/// `legal` differs from the legal actions of the rebuilt state, and an
/// [ArgumentError] (from [checkTrainingSeed]) if its game seed is kept for
/// evaluation.
(GameState, List<Action>) positionOfDecision(Map<String, Object?> record) {
  final position = _map(record, 'position');
  final view = _map(record, 'view');
  final s = stateFromPositionLine({
    for (final key in [
      'seed',
      'dealer',
      'turn',
      'hands',
      'stock',
      'discard_pile',
      'scores',
      'hands_won',
    ])
      key: _needed(position, key, 'position.'),
    'hand_no': _needed(record, 'hand_no'),
    'phase': _needed(record, 'phase'),
    'history': _needed(view, 'history', 'view.'),
    'taken_this_turn': _present(view, 'taken_this_turn', 'view.'),
  });
  checkTrainingSeed(s.seed);
  final legal = legalActions(s);
  final ids = _needed(record, 'legal') as List;
  final legalIds = [for (final a in legal) a.id];
  if (ids.length != legalIds.length ||
      [for (var i = 0; i < ids.length; i++) i]
          .any((i) => ids[i] != legalIds[i])) {
    throw FormatException(
      'legal $ids differs from the legal actions of the position: '
      '$legalIds',
    );
  }
  return (s, legal);
}

Map<String, Object?> _map(Map<String, Object?> record, String key) {
  final value = _needed(record, key);
  if (value is! Map<String, Object?>) {
    throw FormatException('field "$key" is not an object');
  }
  return value;
}

/// The value of [key], which must be there and not null.
Object _needed(Map<String, Object?> m, String key, [String prefix = '']) =>
    _present(m, key, prefix) ??
    (throw FormatException('field "$prefix$key" is null'));

/// The value of [key], which must be there but may be null.
Object? _present(Map<String, Object?> m, String key, [String prefix = '']) {
  if (!m.containsKey(key)) {
    throw FormatException('missing field "$prefix$key"');
  }
  return m[key];
}
