import 'dart:convert';

import 'package:gin_engine/gin_engine.dart';

import 'prompt.dart';

/// Writes the JSONL decision log: one line per LLM decision, one per game.
///
/// Pass [onDecision] to `playGame` and call [onGameEnd] with its record.
/// Decisions without a `model` in their meta (bots, humans) are not logged.
final class DecisionLog {
  DecisionLog({
    required this.write,
    required this.now,
    required this.gameId,
    this.device,
  });

  /// Receives each line, without a newline.
  final void Function(String line) write;
  final DateTime Function() now;
  final String gameId;

  /// Where the model ran (`cpu`, `gpu`); when set, every line carries it as
  /// `device`. Left out when null.
  final String? device;

  /// The provider name of the llamadart adapter.
  static const _localProvider = 'llama.cpp';

  void onDecision(GameState before, int seat, List<Action> legal, Decision d) {
    final meta = d.meta;
    if (!meta.containsKey('model')) return;
    final provider = meta['provider'];
    write(
      jsonEncode({
        'type': 'decision',
        'ts': now().toUtc().toIso8601String(),
        'game_id': gameId,
        'hand_no': before.handNo,
        'turn': before.history.length,
        'phase': before.phase.name,
        'seat': seat,
        'player_type': provider == _localProvider ? 'local_llm' : provider,
        'model': meta['model'],
        'provider': provider,
        'prompt_version': meta['prompt_version'],
        'mode': meta['mode'],
        'reasoning': meta['mode'] == AnswerMode.jsonReason.wire,
        'sampling': meta['sampling'],
        'view': _view(viewFor(before, seat)),
        'legal': [for (final a in legal) a.id],
        'legal_order': meta['legal_order'],
        'raw_output': meta['raw_output'],
        'reason': d.reason,
        'action': d.action.id,
        'valid': meta['valid'],
        'retry': meta['retry'],
        'fallback': meta['fallback'],
        'error': meta['error'],
        'tokens': meta['tokens'],
        'latency_ms': meta['latency_ms'],
        'cost_usd': null,
        'seed': before.seed,
        'position': _position(before),
        'device': ?device,
      }),
    );
  }

  /// [playerTypes] by seat, e.g. `local_llm`, `bot`, `human`. [networks] by
  /// seat: the name of a bot's network, null for a human or a model; left out
  /// of the line when empty.
  void onGameEnd(
    GameRecord r,
    List<String> playerTypes, {
    List<String?> networks = const [],
  }) {
    write(
      jsonEncode({
        'type': 'game',
        'game_id': gameId,
        'seed': r.seed,
        'players': r.players,
        'player_types': playerTypes,
        'winner': r.winner,
        'final_scores': r.finalScores,
        'hands': r.hands,
        // The winning seat of every hand in order; null for a drawn hand.
        'hand_winners': [for (final h in r.handResults) h.winner],
        if (networks.isNotEmpty) 'networks': networks,
        'device': ?device,
      }),
    );
  }
}

List<String> _cards(List<Card> cards) => [for (final c in cards) '$c'];

Map<String, Object?> _view(PlayerView v) => {
  'seat': v.seat,
  'hand': _cards(v.hand),
  'discard_pile': _cards(v.discardPile),
  'stock_count': v.stockCount,
  'history': [
    for (final m in v.history) {'seat': m.seat, 'action': m.action.id},
  ],
  'scores': v.scores,
  'phase': v.phase.name,
  'hand_no': v.handNo,
  'taken_this_turn': v.takenThisTurn?.toString(),
};

/// The full position: both hands, stock (top last), discard pile (top last).
Map<String, Object?> _position(GameState s) => {
  'hands': [for (final h in s.hands) _cards(h)],
  'stock': _cards(s.stock),
  'discard_pile': _cards(s.discardPile),
  'seed': s.seed,
  'dealer': s.dealer,
  'turn': s.turn,
  'scores': s.scores,
  'hands_won': s.handsWon,
};
