import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

/// The decoded lines of the position file at [path], blank lines skipped.
///
/// Throws a [FormatException] with a message for a missing file, or one naming
/// the line for a line that is not a JSON object or has no Teacher `values`.
List<Map<String, Object?>> readLabelledPositions(String path) {
  final file = File(path);
  if (!file.existsSync()) throw FormatException('no file $path');
  final lines = <Map<String, Object?>>[];
  for (final (i, text) in file.readAsLinesSync().indexed) {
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
