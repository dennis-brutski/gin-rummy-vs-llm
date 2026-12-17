import 'package:gin_engine/gin_engine.dart' as engine;

import '../game/game_store.dart';

/// One hand of a replayed game.
class ReplayHand {
  const ReplayHand({
    required this.start,
    required this.end,
    required this.last,
  });

  /// The index of the hand's deal in the steps of the game.
  final int start;

  /// The index of the hand's last step.
  final int end;

  /// The position after the hand's last step.
  final engine.GameState last;

  int get number => last.handNo;

  /// How the hand ended; null when the game stopped in the middle of it.
  engine.HandResult? get result => switch (last.phase) {
    engine.Phase.handOver || engine.Phase.gameOver => last.lastHand,
    _ => null,
  };

  bool get endsGame => last.phase == engine.Phase.gameOver;
}

/// The hands of the game [steps], in order.
List<ReplayHand> replayHands(List<ReplayStep> steps) {
  final deals = [
    for (final (i, s) in steps.indexed)
      if (s.action == null) i,
  ];
  return [
    for (final (n, start) in deals.indexed)
      if ((n + 1 < deals.length ? deals[n + 1] : steps.length) - 1
          case final end)
        ReplayHand(start: start, end: end, last: steps[end].state),
  ];
}

/// The card that [step] added to the hand of the seat that moved; null when
/// it was no draw.
engine.Card? drawnCard(ReplayStep step) {
  final before = step.before;
  if (before == null) return null;
  final held = before.hands[before.turn].toSet();
  return step.state.hands[before.turn]
      .where((c) => !held.contains(c))
      .firstOrNull;
}
