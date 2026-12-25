import 'package:gin_engine/gin_engine.dart' as engine;

import '../game/action_text.dart';
import '../game/game_steps.dart';

/// One turn of the hand in [handHistory]: a pass, or a draw and what
/// followed it.
class HistoryRow {
  const HistoryRow({
    required this.number,
    required this.seat,
    required this.parts,
    this.reason,
  });

  /// 1 for the hand's first turn.
  final int number;
  final int seat;

  /// The turn in words: [String]s and [engine.Card]s, in reading order.
  final List<Object> parts;

  /// The latest reason given for a move of the turn.
  final String? reason;

  /// [parts] as plain text, cards as `8♥`.
  String get text => parts.join();
}

/// The turns of the current hand of [steps], from its deal on, newest first.
List<HistoryRow> handHistory(List<ReplayStep> steps) {
  final turns = currentHand(steps).turns;
  return [
    for (final (i, turn) in turns.indexed.toList().reversed)
      HistoryRow(
        number: i + 1,
        seat: turn.seat,
        parts: describeTurn([
          for (final s in turn.steps) s.action!,
        ], upcard: turn.steps.first.before!.discardPile.lastOrNull),
        reason: turn.steps.reversed
            .map((s) => s.decision?.reason)
            .nonNulls
            .firstOrNull,
      ),
  ];
}
