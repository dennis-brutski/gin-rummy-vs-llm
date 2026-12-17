import 'dart:convert';

import 'package:gin_app/src/game/decision_log_store.dart';
import 'package:gin_llm/gin_llm.dart';

/// A [DecisionLogStore] in memory; counts the exports.
class MemoryDecisionLog implements DecisionLogStore {
  final _lines = <String>[];

  /// How often a log was exported; [export] without a log does not count.
  int exports = 0;

  /// The records written so far, with every field, in order.
  List<Map<String, Object?>> get entries => [
    for (final l in _lines) jsonDecode(l) as Map<String, Object?>,
  ];

  /// The [entries] of [type], `decision` or `game`.
  List<Map<String, Object?>> ofType(String type) => [
    for (final e in entries)
      if (e['type'] == type) e,
  ];

  /// Adds [records] as if they had been logged.
  void addAll(Iterable<Map<String, Object?>> records) =>
      _lines.addAll(records.map(jsonEncode));

  @override
  DecisionLog ofGame(String gameId) =>
      DecisionLog(write: _lines.add, now: DateTime.now, gameId: gameId);

  @override
  Future<List<LoggedDecision>> decisions(String gameId) async => [
    for (final r in await records())
      if (r is LoggedDecision && r.gameId == gameId) r,
  ];

  @override
  Future<List<LogRecord>> records() =>
      parseDecisionLog(Stream.fromIterable(_lines));

  @override
  Future<bool> export() async {
    if (_lines.isEmpty) return false;
    exports++;
    return true;
  }
}
