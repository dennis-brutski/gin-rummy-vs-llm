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

/// The games and decisions of `decisions.jsonl` in [documents], as
/// [parseDecisionLog] gives them; empty when there is no log yet.
Future<List<LogRecord>> readDecisionLog(Directory documents) async {
  final file = File('${documents.path}/$decisionLogName');
  if (!file.existsSync()) return [];
  return parseDecisionLog(
    file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter()),
  );
}
