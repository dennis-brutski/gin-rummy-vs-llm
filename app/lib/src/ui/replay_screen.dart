import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../game/decision_log_store.dart';
import '../game/game_store.dart';
import '../models/bot_catalog.dart';
import '../models/model_catalog.dart';
import 'action_text.dart';
import 'hand_view.dart';
import 'icon_control.dart';
import 'piles.dart';
import 'reason_bubble.dart';
import 'screen_header.dart';
import 'seat_header.dart';
import 'theme.dart';

/// A finished game, move by move: both hands face up, the move just made and,
/// for a model's move, its reason.
///
/// [decisions] are this game's decisions in the decision log.
class ReplayScreen extends StatefulWidget {
  const ReplayScreen({
    super.key,
    required this.game,
    required this.decisions,
    required this.catalog,
  });

  final SavedGame game;

  /// Names the players; an id no longer in it is shown as is.
  final ModelCatalog catalog;
  final List<LoggedDecision> decisions;

  @override
  State<ReplayScreen> createState() => _ReplayScreenState();
}

class _ReplayScreenState extends State<ReplayScreen> {
  late final _steps = replaySteps(
    widget.game.seed,
    widget.game.actions,
    reasons: reasonsByMove(widget.decisions),
  );
  int _at = 0;

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ScreenHeader('Replay'),
              const SizedBox(height: 12),
              if (steps == null)
                const Expanded(
                  child: Center(
                    child: Text(
                      'This game no longer replays',
                      style: TextStyle(color: AppColors.muted),
                    ),
                  ),
                )
              else
                ..._replay(steps),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _replay(List<ReplayStep> steps) {
    final step = steps[_at];
    final s = step.state;
    final players = widget.game.players;
    final human = players.contains('human');
    final move = steps.take(_at + 1).where((s) => s.action != null).length;
    return [
      Text(
        'Hand ${s.handNo} · Move $move of ${widget.game.actions.length}',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13, color: AppColors.muted),
      ),
      const SizedBox(height: 12),
      Expanded(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _move(step),
              const SizedBox(height: 12),
              for (final seat in [0, 1]) ...[
                SeatHeader(
                  name: widget.catalog.label(players[seat]),
                  score: s.scores[seat],
                  isAi: players[seat] != 'human',
                  // Two AIs are told apart as on the spectator screen.
                  accent: human
                      ? null
                      : seat == 0
                      ? AppColors.amber
                      : AppColors.teal,
                ),
                const SizedBox(height: 8),
                HandView(cards: s.hands[seat], title: 'Hand'),
                const SizedBox(height: 12),
              ],
              Piles(
                stock: s.stock.length,
                discard: s.discardPile.isEmpty ? null : s.discardPile.last,
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconControl(
            label: 'Step back',
            icon: Icons.skip_previous_rounded,
            onPressed: _at == 0 ? null : () => setState(() => _at--),
          ),
          const SizedBox(width: 12),
          IconControl(
            label: 'Step forward',
            icon: Icons.skip_next_rounded,
            primary: _at < steps.length - 1,
            onPressed: _at == steps.length - 1
                ? null
                : () => setState(() => _at++),
          ),
        ],
      ),
    ];
  }

  /// What happened in [step], with the reason when a model moved.
  Widget _move(ReplayStep step) {
    final ReplayStep(:action, :seat, :decision) = step;
    if (action == null || seat == null) {
      return _MoveText('Hand ${step.state.handNo} is dealt.');
    }
    final player = widget.game.players[seat];
    final name = widget.catalog.label(player);
    final text = '$name: ${describeAction(action)}';
    if (player == 'human' || botById(player) != null) {
      return _MoveText('$text${_ending(step.state)}');
    }
    final reason = decision?.reason;
    return ReasonBubble(
      name: name,
      text: reason != null && reason.isNotEmpty
          ? '“$reason”'
          : 'No reason given',
      move: '$text${_ending(step.state)}',
      maxLines: null,
      moveMaxLines: 2,
    );
  }

  /// ` Hand to You, 25 points.` after the last move of a hand, otherwise nothing.
  String _ending(engine.GameState s) {
    if (s.phase != engine.Phase.handOver && s.phase != engine.Phase.gameOver) {
      return '';
    }
    final result = s.lastHand!;
    final winner = result.winner;
    if (winner == null) return ' The hand is a draw.';
    final name = widget.catalog.label(widget.game.players[winner]);
    return ' Hand to $name, ${result.points} points.';
  }
}

class _MoveText extends StatelessWidget {
  const _MoveText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 13, color: AppColors.text),
      ),
    );
  }
}
