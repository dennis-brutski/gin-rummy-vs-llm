import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

import 'primer.dart';

/// Bumped on any change to the primer, view text or answer instructions.
const String promptVersion = 'v2';

/// The version logged with a decision: the short form leaves out the rules.
String promptVersionFor({required bool withRules}) =>
    withRules ? promptVersion : '$promptVersion-short';

/// How the model is asked to answer. [wire] is the name used in logs and
/// settings.
enum AnswerMode {
  jsonAction('json_action'),
  jsonReason('json_reason'),
  score('score');

  const AnswerMode(this.wire);

  final String wire;
}

/// One decision's prompt: the system message, the user message and the legal
/// actions in the order shown (letter `A` = `order[0]`).
final class Prompt {
  Prompt({
    required this.system,
    required this.user,
    required List<Action> order,
  }) : order = List.unmodifiable(order);

  final String system;
  final String user;
  final List<Action> order;
}

/// The shuffle seed for one decision of the game started with [gameSeed].
int shuffleSeedFor(int gameSeed, PlayerView view) =>
    gameSeed * 100003 + view.handNo * 1009 + view.history.length;

const _recentMoves = 6;

/// The prompt for [view] with the [legal] moves shown in a shuffle seeded by
/// [shuffleSeed]. It gives no engine hints: only what a person at the table
/// sees and remembers, the hand sorted by suit then rank. Without [withRules]
/// the system message is empty and the user message is the same.
Prompt buildPrompt(
  PlayerView view,
  List<Action> legal, {
  required AnswerMode mode,
  required int shuffleSeed,
  String? retryError,
  bool withRules = true,
}) {
  final order = List.of(legal)..shuffle(Random(shuffleSeed));
  final hand = _sorted(view.hand);
  final taken = _sorted(knownOpponentCards(view));
  final pile = view.discardPile;
  final recent = view.history.length > _recentMoves
      ? view.history.sublist(view.history.length - _recentMoves)
      : view.history;
  final me = view.scores[view.seat];
  final them = view.scores[1 - view.seat];

  final lines = [
    'Hand ${view.handNo}. Score: you $me, opponent $them. Game to 100.',
    'Your hand (${hand.length}): ${hand.join(' ')}',
    '${pile.isEmpty ? 'The discard pile is empty.' : 'Discard pile (${_count(pile.length, 'card')}, top card last): ${pile.join(' ')}.'}'
        ' Stock: ${_count(view.stockCount, 'card')}.',
    'Opponent took and still holds: ${taken.isEmpty ? 'nothing' : taken.join(' ')}.',
    if (recent.isEmpty)
      'Recent moves: none yet.'
    else ...[
      'Recent moves, oldest first:',
      for (final e in recent)
        '- ${e.seat == view.seat ? 'you' : 'opponent'}: ${e.action.id}',
    ],
    'Your turn: ${_phaseText(view.phase)}',
    '',
    'Legal moves:',
    for (var i = 0; i < order.length; i++)
      '${String.fromCharCode(0x41 + i)}) ${order[i].id}',
    '',
    _answerLine(mode),
    if (retryError != null) ...[
      '',
      'Your last answer was not accepted: $retryError. Answer again.',
    ],
  ];
  return Prompt(
    system: withRules ? rulesPrimer : '',
    user: lines.join('\n'),
    order: order,
  );
}

/// [cards] by suit, then rank.
List<Card> _sorted(Iterable<Card> cards) => List.of(cards)
  ..sort(
    (a, b) => a.suit.index != b.suit.index
        ? a.suit.index - b.suit.index
        : a.rank - b.rank,
  );

String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

String _phaseText(Phase phase) => switch (phase) {
  Phase.upcard => 'take or pass the face-up card.',
  Phase.draw => 'draw.',
  Phase.discard => 'discard.',
  Phase.handOver || Phase.gameOver => throw ArgumentError.value(
    phase,
    'phase',
    'no decision to make',
  ),
};

String _answerLine(AnswerMode mode) => switch (mode) {
  AnswerMode.jsonAction =>
    'Reply with JSON: {"action": "<the exact text of one legal move>"}',
  AnswerMode.jsonReason =>
    'Reply with JSON: {"reason": "<one or two sentences>", '
        '"action": "<the exact text of one legal move>"}',
  AnswerMode.score => 'Answer with the letter of your move only.',
};
