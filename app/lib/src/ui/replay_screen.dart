import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../game/action_text.dart';
import '../game/decision_log_store.dart';
import '../game/game_steps.dart';
import '../game/game_store.dart';
import '../game/hand_reviewer.dart';
import '../models/model_catalog.dart';
import '../models/participant.dart';
import 'icon_control.dart';
import 'replay_frame.dart';
import 'replay_hand.dart';
import 'replay_hand_list.dart';
import 'replay_panel.dart';
import 'replay_table.dart';
import 'theme.dart';

/// A finished game, move by move: both hands face up, and between them the
/// piles, the move just made and, for a model's move, its reason. On a phone
/// held sideways, the controls are in the top bar. Where a costly move comes
/// next, the panel and the cards show it and what was better.
///
/// [decisions] are this game's decisions in the decision log.
class ReplayScreen extends StatefulWidget {
  const ReplayScreen({
    super.key,
    required this.game,
    required this.decisions,
    required this.catalog,
    this.startAt = 0,
    this.reviewer,
  });

  final SavedGame game;

  /// Names the players; an id no longer in it is shown as is.
  final ModelCatalog catalog;
  final List<LoggedDecision> decisions;

  /// The index of the step to open, among the game's [replaySteps].
  final int startAt;

  /// Has the reviews of the game's hands; null marks no costly moves.
  final HandReviewer? reviewer;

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
  late int _at = widget.startAt;

  /// The costly moves by the index of the step just before them, in order.
  Map<int, engine.CostlyMove> get _costly {
    final reviewer = widget.reviewer;
    if (reviewer == null) return const {};
    return {
      for (final hand in _hands)
        for (final costly in [
          ...?reviewer.reviewOf(widget.game.seed, hand.number)?.costly,
        ]..sort((a, b) => a.move.compareTo(b.move)))
          if (hand.start + costly.move < hand.end)
            hand.start + costly.move: costly,
    };
  }

  /// The width of the move's text in the top bar: the same for every move, so
  /// that the buttons stay under the finger.
  static const double _moveWidth = 112;

  /// The index in [_hands] of the hand shown.
  int get _hand => _hands.lastIndexWhere((h) => h.start <= _at);

  /// Who played, by seat.
  List<Participant> get _players => [
    for (final id in widget.game.players)
      Participant.fromId(id, widget.catalog),
  ];

  /// The seats from the top of the screen: the human is at the bottom.
  List<int> get _seats => _players[0].isHuman ? [1, 0] : [0, 1];

  void _goTo(int step) => setState(() => _at = step);

  @override
  Widget build(BuildContext context) {
    final steps = _steps;
    if (steps == null) {
      return const ReplayFrame(
        title: 'Replay',
        table: Center(
          child: Text(
            'This game no longer replays',
            style: TextStyle(color: AppColors.muted),
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: Listenable.merge([widget.reviewer]),
      builder: (context, _) => _replay(steps, _costly),
    );
  }

  Widget _replay(List<ReplayStep> steps, Map<int, engine.CostlyMove> costly) {
    return ReplayFrame(
      title: 'Replay',
      beside: ({required inBar}) => _HandButton(
        'Hand ${_hands[_hand].number} of ${_hands.length}',
        onPressed: _chooseHand,
      ),
      table: _table(steps[_at], costly),
      controls: ({required inBar}) => inBar || costly.isEmpty
          ? _controls(steps, inBar: inBar)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _jumps(costly),
                const SizedBox(height: 8),
                _controls(steps, inBar: false),
              ],
            ),
    );
  }

  Future<void> _chooseHand() async {
    final hand = await showHandList(
      context,
      hands: _hands,
      shown: _hand,
      names: [for (final p in _players) p.label],
      // You first, as in the table's menu.
      seats: _players.any((p) => p.isHuman) ? _seats.reversed.toList() : _seats,
    );
    if (hand != null && mounted) _goTo(hand.start);
  }

  /// Both hands and the panel between them.
  Widget _table(ReplayStep step, Map<int, engine.CostlyMove> costly) {
    final next = costly[_at];
    return ReplayTable(
      top: (w) => _handOf(_seats.first, step, w, next),
      panel: _panel(step, next, costly.isEmpty ? null : _jumps(costly)),
      bottom: (w) => _handOf(_seats.last, step, w, next),
    );
  }

  /// The card that [action] throws; null when it throws none.
  static engine.Card? _thrown(engine.Action? action) => switch (action) {
    engine.Discard(:final card) => card,
    engine.Knock(:final discard) || engine.Gin(:final discard) => discard,
    _ => null,
  };

  ReplayHandView _handOf(
    int seat,
    ReplayStep step,
    double cardWidth,
    engine.CostlyMove? costly,
  ) {
    final s = step.state;
    final player = _players[seat];
    return ReplayHandView(
      name: player.label,
      isAi: !player.isHuman,
      // Two AIs are told apart as on the spectator screen.
      accent: _players.any((p) => p.isHuman)
          ? null
          : seat == 0
          ? AppColors.amber
          : AppColors.teal,
      score: s.scores[seat],
      cards: s.hands[seat],
      cardWidth: cardWidth,
      fresh: drawnCard(step, seat),
      threw: player.isHuman ? _thrown(costly?.played) : null,
      better: player.isHuman ? _thrown(costly?.better) : null,
    );
  }

  ReplayPanel _panel(
    ReplayStep step,
    engine.CostlyMove? costly,
    Widget? jumps,
  ) {
    final s = step.state;
    final (:move, :reason) = describeStep(step, _players);
    return ReplayPanel(
      stock: s.stock.length,
      discard: s.discardPile.lastOrNull,
      move: move,
      reason: reason,
      costly: costly,
      jumps: jumps,
    );
  }

  /// The buttons to the costly moves before and after the step shown, and how
  /// many there are.
  Widget _jumps(Map<int, engine.CostlyMove> costly) {
    final previous = costly.keys.where((step) => step < _at).lastOrNull;
    final next = costly.keys.where((step) => step > _at).firstOrNull;
    return Row(
      children: [
        IconControl(
          label: 'Previous costly move',
          icon: Icons.keyboard_double_arrow_left_rounded,
          inBar: true,
          onPressed: previous == null ? null : () => _goTo(previous),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: SizedBox(
            height: 44,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                costly.length == 1
                    ? '1 costly move'
                    : '${costly.length} costly moves',
                maxLines: 1,
                style: const TextStyle(fontSize: 13, color: AppColors.amber),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconControl(
          label: 'Next costly move',
          icon: Icons.keyboard_double_arrow_right_rounded,
          inBar: true,
          onPressed: next == null ? null : () => _goTo(next),
        ),
      ],
    );
  }

  /// The step buttons and the move shown, over the whole width or, [inBar],
  /// as small as the top bar needs them.
  Widget _controls(List<ReplayStep> steps, {required bool inBar}) {
    final hand = _hand;
    final ReplayHand(:start, :end) = _hands[hand];
    final last = steps.length - 1;
    final move = steps.take(_at + 1).where((s) => s.action != null).length;
    final count = SizedBox(
      height: 48,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          'Move $move of ${widget.game.actions.length}',
          maxLines: 1,
          style: const TextStyle(fontSize: 13, color: AppColors.muted),
        ),
      ),
    );
    return Row(
      mainAxisSize: inBar ? MainAxisSize.min : MainAxisSize.max,
      children: [
        IconControl(
          label: 'Start of hand',
          icon: Icons.skip_previous_rounded,
          inBar: inBar,
          onPressed: _at == 0
              ? null
              : () => _goTo(_at > start ? start : _hands[hand - 1].start),
        ),
        const SizedBox(width: 8),
        IconControl(
          label: 'Step back',
          icon: Icons.chevron_left_rounded,
          inBar: inBar,
          onPressed: _at == 0 ? null : () => _goTo(_at - 1),
        ),
        const SizedBox(width: 8),
        inBar
            ? SizedBox(width: _moveWidth, child: count)
            : Expanded(child: count),
        const SizedBox(width: 8),
        IconControl(
          label: 'Step forward',
          icon: Icons.chevron_right_rounded,
          inBar: inBar,
          primary: _at < last,
          onPressed: _at == last ? null : () => _goTo(_at + 1),
        ),
        const SizedBox(width: 8),
        IconControl(
          label: 'End of hand',
          icon: Icons.skip_next_rounded,
          inBar: inBar,
          onPressed: _at == last
              ? null
              : () => _goTo(_at < end ? end : _hands[hand + 1].end),
        ),
      ],
    );
  }
}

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
