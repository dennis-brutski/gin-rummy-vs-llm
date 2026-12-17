import 'dart:math' as math;

import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../game/decision_log_store.dart';
import '../game/game_store.dart';
import '../models/model_catalog.dart';
import 'action_text.dart';
import 'icon_control.dart';
import 'replay_hand.dart';
import 'replay_hand_list.dart';
import 'replay_hands.dart';
import 'replay_panel.dart';
import 'screen_header.dart';
import 'theme.dart';

/// A finished game, move by move: both hands face up, and between them the
/// piles, the move just made and, for a model's move, its reason.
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
  late final _hands = replayHands(_steps ?? const []);
  int _at = 0;

  /// The index in [_hands] of the hand shown.
  int get _hand => _hands.lastIndexWhere((h) => h.start <= _at);

  List<String> get _players => widget.game.players;

  /// The seats from the top of the screen: the human is at the bottom.
  List<int> get _seats => _players[0] == 'human' ? [1, 0] : [0, 1];

  void _goTo(int step) => setState(() => _at = step);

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
              ScreenHeader(
                'Replay',
                trailing: steps == null
                    ? null
                    : _HandButton(
                        'Hand ${_hands[_hand].number} of ${_hands.length}',
                        onPressed: _chooseHand,
                      ),
              ),
              const SizedBox(height: 8),
              if (steps == null)
                const Expanded(
                  child: Center(
                    child: Text(
                      'This game no longer replays',
                      style: TextStyle(color: AppColors.muted),
                    ),
                  ),
                )
              else ...[
                Expanded(child: _table(steps[_at])),
                const SizedBox(height: 8),
                _controls(steps),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _chooseHand() async {
    final hand = await showHandList(
      context,
      hands: _hands,
      shown: _hand,
      names: [for (final p in _players) widget.catalog.label(p)],
      // You first, as in the table's menu.
      seats: _players.contains('human') ? _seats.reversed.toList() : _seats,
    );
    if (hand != null && mounted) _goTo(hand.start);
  }

  /// Both hands and the panel between them: the widest cards that leave the
  /// panel room for the piles, and scrolling when none do.
  Widget _table(ReplayStep step) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final least = ReplayPanel.minHeight(context);
        double left(double cardWidth) =>
            constraints.maxHeight -
            2 * ReplayHandView.heightOf(context, cardWidth) -
            _gap;
        final cardWidth = _cardWidths.firstWhere(
          (w) => left(w) >= least,
          orElse: () => _cardWidths.last,
        );
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _handOf(_seats.first, step, cardWidth),
            SizedBox(
              height: math.max(least, left(cardWidth)),
              child: _panel(step),
            ),
            const SizedBox(height: _gap),
            _handOf(_seats.last, step, cardWidth),
          ],
        );
        return left(cardWidth) >= least
            ? content
            : SingleChildScrollView(child: content);
      },
    );
  }

  Widget _handOf(int seat, ReplayStep step, double cardWidth) {
    final s = step.state;
    final player = _players[seat];
    return ReplayHandView(
      name: widget.catalog.label(player),
      isAi: player != 'human',
      // Two AIs are told apart as on the spectator screen.
      accent: _players.contains('human')
          ? null
          : seat == 0
          ? AppColors.amber
          : AppColors.teal,
      score: s.scores[seat],
      cards: s.hands[seat],
      cardWidth: cardWidth,
      fresh: step.seat == seat ? drawnCard(step) : null,
    );
  }

  Widget _panel(ReplayStep step) {
    final s = step.state;
    final (:move, :reason) = describeStep(step, _players, widget.catalog);
    return ReplayPanel(
      stock: s.stock.length,
      discard: s.discardPile.lastOrNull,
      move: move,
      reason: reason,
      moveMaxLines: _moveMaxLines(step),
    );
  }

  /// Two lines hold a move of a player with a short name. A long name, large
  /// text or the end of a hand, with who won it, may take more.
  int? _moveMaxLines(ReplayStep step) {
    final seat = step.seat;
    final long =
        seat != null && widget.catalog.label(_players[seat]).length > 16;
    final large = MediaQuery.textScalerOf(context).scale(1) > 1;
    final ended = _at == _hands[_hand].end;
    return long || large || ended ? null : 2;
  }

  Widget _controls(List<ReplayStep> steps) {
    final hand = _hand;
    final ReplayHand(:start, :end) = _hands[hand];
    final last = steps.length - 1;
    final move = steps.take(_at + 1).where((s) => s.action != null).length;
    return Row(
      children: [
        IconControl(
          label: 'Start of hand',
          icon: Icons.skip_previous_rounded,
          onPressed: _at == 0
              ? null
              : () => _goTo(_at > start ? start : _hands[hand - 1].start),
        ),
        const SizedBox(width: 8),
        IconControl(
          label: 'Step back',
          icon: Icons.chevron_left_rounded,
          onPressed: _at == 0 ? null : () => _goTo(_at - 1),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SizedBox(
            height: 48,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'Move $move of ${widget.game.actions.length}',
                maxLines: 1,
                style: const TextStyle(fontSize: 13, color: AppColors.muted),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconControl(
          label: 'Step forward',
          icon: Icons.chevron_right_rounded,
          primary: _at < last,
          onPressed: _at == last ? null : () => _goTo(_at + 1),
        ),
        const SizedBox(width: 8),
        IconControl(
          label: 'End of hand',
          icon: Icons.skip_next_rounded,
          onPressed: _at == last
              ? null
              : () => _goTo(_at < end ? end : _hands[hand + 1].end),
        ),
      ],
    );
  }
}

/// The widths the cards may have, the first that fits is used.
const _cardWidths = [52.0, 46.0, 40.0];

/// The space between the panel and the hand below it.
const double _gap = 4;

/// Says which hand is shown and opens the list of hands.
class _HandButton extends StatelessWidget {
  const _HandButton(this.text, {required this.onPressed});

  final String text;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.only(left: 14, right: 8),
        backgroundColor: AppColors.surface,
      ),
      onPressed: onPressed,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              maxLines: 1,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
          ],
        ),
      ),
    );
  }
}
