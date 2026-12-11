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
