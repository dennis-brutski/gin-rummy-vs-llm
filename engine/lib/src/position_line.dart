import 'dart:convert';

import 'actions.dart';
import 'card.dart';
import 'game.dart';

/// Which of the Teacher's numbers a tool needs on a position line.
enum Labels { none, valuesOnly, valuesAndErrors }

/// A position read from a line that `positionJson` wrote.
final class PositionLine {
  const PositionLine._(
    this.number,
    this.state,
    this.legal,
    this.greedy,
    this.values,
    this.stdErrors,
    this.fields,
  );

  /// The line's number in its file, from 1, blank lines counted.
  final int number;

  /// The position with its history, so that `viewFor(state, state.turn)` is
  /// what the player saw.
  final GameState state;

  /// The legal actions of [state].
  final List<Action> legal;

  /// The id of the action Greedy picks.
  final String greedy;

  /// The Teacher's value of every legal action, by id and in the order of
  /// [legal]; null if the line does not have them all.
  final Map<String, num>? values;

  /// The standard errors of [values], in the same form.
  final Map<String, num>? stdErrors;

  /// The whole decoded line, with fields this module does not know.
  final Map<String, Object?> fields;
}

/// Reads [text], line [number] of the file at [path].
///
/// Throws a [FormatException] that names the file and the line if [text] is
/// not JSON, lacks a field `positionJson` always writes, does not make a
/// position, has a `legal` other than the engine's legal actions in their
/// order, or lacks a number that [labels] asks for.
PositionLine readPositionLine(
  String text, {
  required String path,
  required int number,
  Labels labels = Labels.none,
}) {
  Never refuse(String why) => throw FormatException('$path line $number: $why');

  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    refuse('not JSON');
  }
  if (decoded is! Map<String, Object?>) refuse('not a JSON object');
  final fields = decoded;

  final String greedy;
  final GameState state;
  final List<Action> legal;
  try {
    // The one field `positionFromFields` does not need.
    final id = presentField(fields, 'greedy');
    if (id is! String) {
      throw const FormatException('field "greedy" is not an action id');
    }
    greedy = id;
    (state, legal) = positionFromFields(fields);
  } on FormatException catch (e) {
    refuse(e.source == null ? e.message : '${e.message}: ${e.source}');
    // Any other malformed line, whatever it throws, is reported by its number.
    // ignore: avoid_catches_without_on_clauses
  } catch (e) {
    refuse('not a position ($e)');
  }

  Map<String, num>? numbers(String key, {required bool needed}) {
    final all = fields[key];
    if (all is! Map) {
      if (!needed) return null;
      refuse('no Teacher $key; write the file with positions.dart --teacher');
    }
    final result = <String, num>{};
    for (final action in legal) {
      final value = all[action.id];
      if (value is! num) {
        if (!needed) return null;
        refuse('no number for "${action.id}" in "$key"');
      }
      result[action.id] = value;
    }
    return result;
  }

  return PositionLine._(
    number,
    state,
    legal,
    greedy,
    numbers('values', needed: labels != Labels.none),
    numbers('std_errors', needed: labels == Labels.valuesAndErrors),
    fields,
  );
}

/// Reads the file at [path] with content [bytes], line by line as they come,
/// each with [readPositionLine]; skips blank lines. Ends with the error of the
/// first bad line.
Stream<PositionLine> readPositionLines(
  String path,
  Stream<List<int>> bytes, {
  Labels labels = Labels.none,
}) async* {
  var number = 0;
  // Split as Latin-1, which takes any byte, so that a line that is not UTF-8
  // is an error of that line.
  await for (final line
      in bytes.transform(latin1.decoder).transform(const LineSplitter())) {
    number++;
    final text = _utf8(line);
    if (text == null) throw FormatException('$path line $number: not UTF-8');
    if (text.trim().isEmpty) continue;
    yield readPositionLine(text, path: path, number: number, labels: labels);
  }
}

String? _utf8(String latin1Line) {
  try {
    return utf8.decode(latin1.encode(latin1Line));
  } on FormatException {
    return null;
  }
}

/// The position of the decoded [fields] of a position line, and its legal
/// actions. Not exported: tools read lines, with [readPositionLine].
///
/// Throws a [FormatException] for a missing field or a `legal` that differs
/// from the legal actions, and what the cast or parser throws for a value of
/// the wrong form.
(GameState, List<Action>) positionFromFields(Map<String, Object?> fields) {
  Object needed(String key) => neededField(fields, key);
  List<Card> cards(Object? texts) => [
    for (final t in texts! as List) Card.parse(t as String),
  ];
  List<int> ints(Object list) => [for (final n in list as List) n as int];

  final taken = presentField(fields, 'taken_this_turn') as String?;
  final s = GameState.debug(
    seed: needed('seed') as int,
    handNo: needed('hand_no') as int,
    dealer: needed('dealer') as int,
    turn: needed('turn') as int,
    phase: Phase.values.byName(needed('phase') as String),
    hands: [for (final h in needed('hands') as List) cards(h)],
    stock: cards(needed('stock')),
    discardPile: cards(needed('discard_pile')),
    scores: ints(needed('scores')),
    handsWon: ints(needed('hands_won')),
    history: [
      for (final m in needed('history') as List)
        (
          seat: (m as Map)['seat'] as int,
          action: actionFromId(m['action'] as String),
        ),
    ],
    takenThisTurn: taken == null ? null : Card.parse(taken),
    lastHand: null,
    finalScores: null,
  );
  if ([s.turn, s.dealer].any((seat) => seat != 0 && seat != 1) ||
      [s.hands, s.scores, s.handsWon].any((bySeat) => bySeat.length != 2)) {
    throw const FormatException('not a position of two seats');
  }
  final legal = legalActions(s);
  final ids = needed('legal') as List;
  final legalIds = [for (final a in legal) a.id];
  if (ids.length != legalIds.length ||
      legalIds.indexed.any((a) => ids[a.$1] != a.$2)) {
    throw FormatException(
      'legal $ids differs from the legal actions of the position: $legalIds',
    );
  }
  return (s, legal);
}

/// The value of [key] in [m], which must be there and not null; an error names
/// it with [prefix] before it. Not exported.
Object neededField(Map<String, Object?> m, String key, [String prefix = '']) =>
    presentField(m, key, prefix) ??
    (throw FormatException('field "$prefix$key" is null'));

/// Like [neededField], but the value may be null. Not exported.
Object? presentField(Map<String, Object?> m, String key, [String prefix = '']) {
  if (!m.containsKey(key)) {
    throw FormatException('missing field "$prefix$key"');
  }
  return m[key];
}
