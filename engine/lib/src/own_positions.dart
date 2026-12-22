import 'dart:convert';

import 'actions.dart';
import 'game.dart';
import 'position_line.dart';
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
  checkTrainingSeed(_needed(position, 'seed', 'position.') as int);
  return positionFromFields({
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
    'legal': _needed(record, 'legal'),
  });
}

/// A position of a decision log and the move played there.
final class LoggedPosition {
  const LoggedPosition(this.state, this.legal, this.played, this.line);

  final GameState state;
  final List<Action> legal;

  /// The record's `action`, an action id, as it stands there; null if it has
  /// none.
  final String? played;

  /// The position line, as `positionJson` writes it.
  final String line;
}

/// The positions of decision logs, in input order: `type: decision` records
/// only, positions with at least two legal actions, and no two with the same
/// line.
final class DecisionPositions {
  DecisionPositions({this.check});

  /// Called for every decision record, also one whose position is not kept,
  /// with its legal actions; throws a [FormatException] to refuse it.
  final void Function(Map<String, Object?> record, List<Action> legal)? check;

  /// The `type: decision` records read.
  int read = 0;

  /// Positions skipped for having one legal action.
  int single = 0;

  /// Positions dropped for equalling an earlier one.
  int duplicates = 0;

  final List<LoggedPosition> positions = [];
  final Set<String> _seen = {};

  /// Adds the records in [lines], the lines of the log at [path]; skips blank
  /// lines.
  ///
  /// Throws a [FormatException] that names the file and the line for a line
  /// that is not a JSON object or that [add] refuses.
  void addLines(String path, List<String> lines) {
    for (final (i, line) in lines.indexed) {
      if (line.trim().isEmpty) continue;
      try {
        add(jsonDecode(line) as Map<String, Object?>);
        // Any bad record, whatever it throws, is reported by its line number.
        // ignore: avoid_catches_without_on_clauses
      } catch (e) {
        throw FormatException('$path line ${i + 1}: ${_message(e)}');
      }
    }
  }

  /// Adds [record] if it is a `type: decision` record and its position is
  /// kept; skips other records.
  ///
  /// Throws what [positionOfDecision] and [check] throw.
  void add(Map<String, Object?> record) {
    if (record['type'] != 'decision') return;
    read++;
    final (s, legal) = positionOfDecision(record);
    check?.call(record, legal);
    if (legal.length < 2) {
      single++;
      return;
    }
    final line = positionJson(s, legal);
    if (!_seen.add(line)) {
      duplicates++;
      return;
    }
    final played = record['action'];
    positions.add(
      LoggedPosition(s, legal, played is String ? played : null, line),
    );
  }
}

String _message(Object e) => switch (e) {
  FormatException(:final message) => message,
  ArgumentError(:final message) => '$message',
  _ => 'not a decision record ($e)',
};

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
