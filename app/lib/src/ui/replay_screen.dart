import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/game_store.dart';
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
/// [decisions] are this game's `decision` lines of the decision log.
class ReplayScreen extends StatefulWidget {
  const ReplayScreen({super.key, required this.game, required this.decisions});

  final SavedGame game;
  final List<Map<String, Object?>> decisions;

  @override
  State<ReplayScreen> createState() => _ReplayScreenState();
}

class _ReplayScreenState extends State<ReplayScreen> {
  late final _steps = replaySteps(widget.game.seed, widget.game.actions);

  /// The reason by hand number and turn; of a move logged twice (the app was
  /// closed before it was saved) the later one, which was played.
  late final _reasons = {
    for (final d in widget.decisions) (d['hand_no'], d['turn']): d['reason'],
  };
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
                  name: playerLabel(players[seat]),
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
    final ReplayStep(:before, :action, :seat) = step;
    if (before == null || action == null || seat == null) {
      return _MoveText('Hand ${step.state.handNo} is dealt.');
    }
    final player = widget.game.players[seat];
    final name = playerLabel(player);
    final text = '$name: ${describeAction(action)}';
    if (player == 'human' || player == 'bot') {
      return _MoveText('$text${_ending(step.state)}');
    }
    final reason = _reasons[(before.handNo, before.history.length)];
    return ReasonBubble(
      name: name,
      text: reason is String && reason.isNotEmpty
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
    final name = playerLabel(widget.game.players[winner]);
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
