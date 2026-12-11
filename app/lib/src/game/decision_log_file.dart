import 'dart:convert';
import 'dart:io';

import 'package:gin_llm/gin_llm.dart';

/// The decision log's file name in the documents folder.
const decisionLogName = 'decisions.jsonl';

/// A [DecisionLog] appending to `decisions.jsonl` in [documents].
DecisionLog decisionLogFile(Directory documents, {required String gameId}) {
  final file = File('${documents.path}/$decisionLogName');
  return DecisionLog(
    write: (line) {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    },
    now: DateTime.now,
    gameId: gameId,
  );
}

/// Every line of `decisions.jsonl` in [documents], without the bulky fields
/// no screen shows (positions, legal moves, raw output). Damaged lines are
/// skipped; empty when there is no log yet.
Future<List<Map<String, Object?>>> readDecisionLog(Directory documents) async {
  final file = File('${documents.path}/$decisionLogName');
  if (!file.existsSync()) return [];
  final lines = <Map<String, Object?>>[];
  final text = file
      .openRead()
      .transform(const Utf8Decoder(allowMalformed: true))
      .transform(const LineSplitter());
  await for (final line in text) {
    try {
      final json = jsonDecode(line) as Map<String, Object?>;
      const [
        'view',
        'legal',
        'legal_order',
        'position',
        'raw_output',
      ].forEach(json.remove);
      lines.add(json);
    } on Object {
      // A line cut off by a crash, or empty.
    }
  }
  return lines;
}
