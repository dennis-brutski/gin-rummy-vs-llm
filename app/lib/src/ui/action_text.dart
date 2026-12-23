import 'package:gin_engine/gin_engine.dart' as engine;

import '../game/game_store.dart';
import '../models/participant.dart';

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

/// [step] of a game of [players], by seat, in words:
/// `You: Discarded J♥.`, after the last move of a hand also who won it.
///
/// `reason` is why a model moved; null when it gave none, for a deal, the
/// human and the bots, who are not asked. [drew], the draw that began the
/// turn, is said before the move.
({String move, String? reason}) describeStep(
  ReplayStep step,
  List<Participant> players, {
  engine.Action? drew,
}) {
  final ReplayStep(:action, :seat, :decision) = step;
  if (action == null || seat == null) {
    return (move: 'Hand ${step.state.handNo} is dealt.', reason: null);
  }
  final player = players[seat];
  final move =
      '${player.label}: '
      '${[if (drew != null) describeAction(drew), describeAction(action)].join(' ')}'
      '${_ending(step.state, players)}';
  if (!player.givesReasons) return (move: move, reason: null);
  final reason = decision?.reason;
  return (
    move: move,
    reason: reason != null && reason.isNotEmpty ? '“$reason”' : null,
  );
}

/// ` Hand to You, 25 points.` after the last move of a hand, otherwise nothing.
String _ending(engine.GameState s, List<Participant> players) {
  if (s.phase != engine.Phase.handOver && s.phase != engine.Phase.gameOver) {
    return '';
  }
  final result = s.lastHand!;
  final winner = result.winner;
  if (winner == null) return ' The hand is a draw.';
  return ' Hand to ${players[winner].label}, ${result.points} points.';
}
