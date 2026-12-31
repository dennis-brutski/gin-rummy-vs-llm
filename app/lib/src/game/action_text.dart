/// Moves in words, for the table, the hand history, the hand result, its
/// review, Watch and Replay. Each says the same move in its own way, on purpose.
///
/// One rule holds for every text here: a card drawn from the stock is never
/// named, as only the player who drew it may know it. A [engine.DrawStock]
/// carries no card; do not look it up in the hands.
library;

import 'package:gin_engine/gin_engine.dart' as engine;

import '../models/participant.dart';
import 'game_steps.dart';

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
/// turn, is said before the move: Watch gives it, as it shows a turn's last move
/// without a look back; Replay does not, as the draw is a step of its own there.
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
  if (!s.isHandOver) return '';
  final result = s.lastHand!;
  final winner = result.winner;
  if (winner == null) return ' The hand is a draw.';
  return ' Hand to ${players[winner].label}, ${result.points} points.';
}

/// The moves of one turn in words, for the hand history: [String]s and
/// [engine.Card]s, in reading order. [upcard] names the card a pass leaves.
List<Object> describeTurn(List<engine.Action> moves, {engine.Card? upcard}) {
  final parts = <Object>[];
  for (final a in moves) {
    if (parts.isNotEmpty) parts.add(', ');
    final words = switch (a) {
      engine.DrawStock() => ['Drew from the stock'],
      engine.TakeDiscard(:final card) ||
      engine.TakeUpcard(:final card) => ['Took ', card, ' from the discard'],
      engine.PassUpcard() =>
        upcard == null ? ['Passed'] : ['Passed on the upcard ', upcard],
      engine.Discard(:final card) => ['discarded ', card],
      engine.Knock(:final discard) => ['knocked with ', discard],
      engine.Gin(:final discard) => ['went gin with ', discard],
      engine.BigGin() => ['big gin'],
    };
    parts.addAll(words);
  }
  if (parts.first case final String s) {
    parts.first = s[0].toUpperCase() + s.substring(1);
  }
  return parts;
}

/// The player's own move, for the review: `You threw 7♦`.
String describePlayed(engine.Action a) => switch (a) {
  engine.DrawStock() => 'You drew from the stock',
  engine.TakeDiscard(:final card) ||
  engine.TakeUpcard(:final card) => 'You took $card',
  engine.PassUpcard() => 'You passed',
  engine.Discard(:final card) => 'You threw $card',
  engine.Knock(:final discard) => 'You knocked with $discard',
  engine.Gin() || engine.BigGin() => 'You went gin',
};

/// The better move, for the review, after `Better: `: `throw 7♣`.
String describeBetter(engine.Action a) => switch (a) {
  engine.DrawStock() => 'draw from the stock',
  engine.TakeDiscard(:final card) ||
  engine.TakeUpcard(:final card) => 'take $card',
  engine.PassUpcard() => 'pass',
  engine.Discard(:final card) => 'throw $card',
  engine.Knock(:final discard) => 'knock with $discard',
  engine.Gin() || engine.BigGin() => 'go gin',
};

/// The turn that [seat], called [name], has just ended, for the table's status
/// line: `Level 1 bot took 4♥ from the discard and discarded K♣. `, with a space
/// at the end. Empty when the last of [steps] is no discard or pass of [seat].
String describeLastTurn(List<ReplayStep> steps, int seat, String name) {
  final last = steps.last;
  if (last.seat != seat) return '';
  final drew = switch (drawBeforeLastMove(steps, seat)) {
    engine.TakeDiscard(:final card) ||
    engine.TakeUpcard(:final card) => 'took $card from the discard and ',
    engine.DrawStock() => 'drew from the stock and ',
    _ => '',
  };
  return switch (last.action) {
    engine.Discard(:final card) => '$name ${drew}discarded $card. ',
    engine.PassUpcard() => '$name passed. ',
    _ => '',
  };
}
