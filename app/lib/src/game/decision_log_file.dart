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

/// The reasons of one game's [decisions] by hand number and turn, as
/// `replaySteps` takes them.
Map<(int, int), String?> reasonsByMove(Iterable<LoggedDecision> decisions) => {
  for (final d in decisions)
    if (d case LoggedDecision(:final handNo?, :final turn?))
      (handNo, turn): d.reason,
};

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

/// The logged reasons of the game [gameId], as [reasonsByMove] gives them;
/// empty when there is no log yet or the game is not in it.
///
/// Decodes only the lines that name the game: most are of other games. Reads
/// the file synchronously, so Continue also works on a widget test's fake clock.
Future<Map<(int, int), String?>> readReasons(
  Directory documents, {
  required String gameId,
}) async {
  final file = File('${documents.path}/$decisionLogName');
  if (!file.existsSync()) return const {};
  final text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
  final id = jsonEncode(gameId);
  final records = await parseDecisionLog(
    Stream.fromIterable(
      LineSplitter.split(text).where((line) => line.contains(id)),
    ),
  );
  return reasonsByMove(
    records.whereType<LoggedDecision>().where((d) => d.gameId == gameId),
  );
}
