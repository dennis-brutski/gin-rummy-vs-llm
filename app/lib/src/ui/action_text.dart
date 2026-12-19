import 'package:gin_engine/gin_engine.dart' as engine;

import '../game/game_store.dart';
import '../models/bot_catalog.dart';
import '../models/model_catalog.dart';

/// A move in words: `Drew from the stock.`, `Discarded J♥.`
String describeAction(engine.Action a) => switch (a) {
  engine.DrawStock() => 'Drew from the stock.',
  engine.TakeDiscard(:final card) => 'Took $card from the discard.',
  engine.TakeUpcard(:final card) => 'Took the upcard $card from the discard.',
  engine.PassUpcard() => 'Passed.',
  engine.Discard(:final card) => 'Discarded $card.',
  engine.Knock(:final discard) => 'Knocked, discarding $discard.',
  engine.Gin(:final discard) => 'Went gin, discarding $discard.',
  engine.BigGin() => 'Big gin.',
};

/// The draw that began [seat]'s latest turn in [steps]; null while that turn
/// is only a draw or a pass, or before the seat has moved. A deal has no seat,
/// so this never reaches back into an earlier hand.
engine.Action? drawBeforeLastMove(List<ReplayStep> steps, int seat) {
  final last = steps.lastIndexWhere((s) => s.seat == seat);
  if (last < 1 || steps[last - 1].seat != seat) return null;
  final before = steps[last - 1].action;
  return switch (before) {
    engine.DrawStock() || engine.TakeDiscard() || engine.TakeUpcard() => before,
    _ => null,
  };
}

/// [step] of a game of [players], named as in [SavedGame.players], in words:
/// `You: Discarded J♥.`, after the last move of a hand also who won it.
///
/// `reason` is why a model moved; null when it gave none, for a deal, the
/// human and the bots, who are not asked. [drew], the draw that began the
/// turn, is said before the move.
({String move, String? reason}) describeStep(
  ReplayStep step,
  List<String> players,
  ModelCatalog catalog, {
  engine.Action? drew,
}) {
  final ReplayStep(:action, :seat, :decision) = step;
  if (action == null || seat == null) {
    return (move: 'Hand ${step.state.handNo} is dealt.', reason: null);
  }
  final player = players[seat];
  final move =
      '${catalog.label(player)}: '
      '${[if (drew != null) describeAction(drew), describeAction(action)].join(' ')}'
      '${_ending(step.state, players, catalog)}';
  if (player == 'human' || botById(player) != null) {
    return (move: move, reason: null);
  }
  final reason = decision?.reason;
  return (
    move: move,
    reason: reason != null && reason.isNotEmpty ? '“$reason”' : null,
  );
}

/// ` Hand to You, 25 points.` after the last move of a hand, otherwise nothing.
String _ending(engine.GameState s, List<String> players, ModelCatalog catalog) {
  if (s.phase != engine.Phase.handOver && s.phase != engine.Phase.gameOver) {
    return '';
  }
  final result = s.lastHand!;
  final winner = result.winner;
  if (winner == null) return ' The hand is a draw.';
  return ' Hand to ${catalog.label(players[winner])}, ${result.points} points.';
}
