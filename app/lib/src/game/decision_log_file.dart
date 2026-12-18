import 'dart:convert';
import 'dart:io';

import 'package:gin_llm/gin_llm.dart';

import 'decision_log_store.dart';
import 'game_store.dart';

/// The decision log as `decisions.jsonl` in a documents folder, one JSON
/// object per line. Exported together with the finished games,
/// [FileGameStore.finishedFile] in the same folder.
class FileDecisionLog implements DecisionLogStore {
  FileDecisionLog(Directory documents, {required this._share})
    : _file = File('${documents.path}/decisions.jsonl'),
      _finishedGames = FileGameStore.finishedFile(documents);

  final File _file;
  final File _finishedGames;

  /// Opens one share sheet for several files.
  final Future<void> Function(List<File> files) _share;

  @override
  DecisionLog ofGame(String gameId) => DecisionLog(
    write: (line) {
      _file.parent.createSync(recursive: true);
      _file.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
    },
    now: DateTime.now,
    gameId: gameId,
  );

  /// Decodes only the lines that name the game: most are of other games. Reads
  /// the file synchronously, so Continue also works on a widget test's fake
  /// clock.
  @override
  Future<List<LoggedDecision>> decisions(String gameId) async {
    if (!_file.existsSync()) return const [];
    final text = utf8.decode(_file.readAsBytesSync(), allowMalformed: true);
    final id = jsonEncode(gameId);
    final records = await parseDecisionLog(
      Stream.fromIterable(
        LineSplitter.split(text).where((line) => line.contains(id)),
      ),
    );
    return [
      for (final r in records)
        if (r is LoggedDecision && r.gameId == gameId) r,
    ];
  }

  @override
  Future<List<LogRecord>> records() async {
    if (!_file.existsSync()) return const [];
    return parseDecisionLog(
      _file
          .openRead()
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter()),
    );
  }

  @override
  Future<bool> export() async {
    final files = [
      for (final f in [_file, _finishedGames])
        if (f.existsSync()) f,
    ];
    if (files.isEmpty) return false;
    await _share(files);
    return true;
  }
}
