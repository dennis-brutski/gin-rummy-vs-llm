import 'dart:async';

import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../game/game_store.dart';
import '../models/participant.dart';
import 'action_text.dart';
import 'icon_control.dart';
import 'phone_layout.dart';
import 'replay_hand.dart';
import 'replay_hands.dart';
import 'replay_panel.dart';
import 'replay_table.dart';
import 'screen_header.dart';
import 'theme.dart';

/// Watching two players (LLMs, or an LLM and a bot) play, laid out as Replay:
/// both hands face up and between them the piles and the latest move (with
/// the turn's draw, its time and reason); `Pause`/`Play`, `Step`, speed, and
/// the match's speed and illegal / fallback counts. On a phone held sideways,
/// the controls are in the top bar and the counts in the panel.
///
/// The game runs only while it is watched: leaving the screen or sending the
/// app to the background pauses it. The caller owns [controller], handles the
/// end of a hand and keeps the screen awake.
class SpectatorScreen extends StatefulWidget {
  const SpectatorScreen({super.key, required this.controller});

  final GameController controller;

  @override
  State<SpectatorScreen> createState() => _SpectatorScreenState();
}

class _SpectatorScreenState extends State<SpectatorScreen>
    with WidgetsBindingObserver {
  GameController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c.addListener(_changed);
    unawaited(_c.start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.removeListener(_changed);
    _c.pause();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _c.pause();
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
  }

  /// Who plays, by seat.
  List<Participant> get _players => [for (final s in _c.seats) s.participant];

  @override
  Widget build(BuildContext context) {
    final s = _c.state;
    final stats = MoveStats(
      _c.decisions.map((d) => DecisionOutcome.of(d.decision)),
    );
    final title = 'Match · Hand ${s.handNo}';
    final live = _LiveChip(paused: _c.paused);
    final counts =
        'Move ${stats.moves} · '
        '${stats.meanSeconds.toStringAsFixed(1)}s/move · '
        'illegal ${stats.illegal} / ${stats.fallbacks} fallback';
    if (isLandscapePhone(context)) {
      return ReplayLandscape(
        header: ScreenHeader.bar(
          title,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: FittedBox(fit: BoxFit.scaleDown, child: live),
              ),
              const SizedBox(width: 12),
              _Controls(controller: _c, inBar: true),
            ],
          ),
        ),
        body: _table(footer: counts),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(title, trailing: live),
              const SizedBox(height: 8),
              Expanded(child: _table()),
              const SizedBox(height: 8),
              _Controls(controller: _c),
              const SizedBox(height: 10),
              Text(
                counts,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _table({String? footer}) => ReplayTable(
    top: (w) => _handOf(0, w),
    panel: _panel(footer),
    bottom: (w) => _handOf(1, w),
  );

  ReplayHandView _handOf(int seat, double cardWidth) {
    final last = _c.steps.last;
    return ReplayHandView(
      name: _players[seat].label,
      isAi: true,
      accent: seat == 0 ? AppColors.amber : AppColors.teal,
      score: _c.state.scores[seat],
      cards: _c.state.hands[seat],
      cardWidth: cardWidth,
      fresh: last.seat == seat ? drawnCard(last) : null,
      thinking: _c.thinkingSeat == seat ? _c.thinkingFor : null,
    );
  }

  /// The piles and the latest move, with the draw that began its turn, its
  /// time and its reason; [footer] as [ReplayPanel.footer].
  ReplayPanel _panel(String? footer) {
    final steps = _c.steps;
    final last = steps.last;
    final seat = last.seat;
    final (:move, :reason) = describeStep(
      last,
      _players,
      drew: seat == null ? null : drawBeforeLastMove(steps, seat),
    );
    final decision = last.decision;
    final outcome = decision == null ? null : DecisionOutcome.of(decision);
    final s = last.state;
    return ReplayPanel(
      stock: s.stock.length,
      discard: s.discardPile.lastOrNull,
      move: [
        move,
        if (outcome?.seconds case final seconds?)
          '${seconds.toStringAsFixed(1)} s',
        if (outcome?.fallback ?? false) 'fallback',
      ].join(' · '),
      reason: reason,
      footer: footer,
    );
  }
}

/// `LIVE` while the game runs, `PAUSED` while it waits.
class _LiveChip extends StatelessWidget {
  const _LiveChip({required this.paused});

  final bool paused;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.amber.withValues(alpha: paused ? 0 : 0.14),
        borderRadius: BorderRadius.circular(999),
        border: paused ? Border.all(color: AppColors.border) : null,
      ),
      child: Text(
        paused ? 'PAUSED' : 'LIVE',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: paused ? AppColors.muted : AppColors.amber,
        ),
      ),
    );
  }
}

/// `Pause`/`Play`, `Step one move` (while paused) and the speed buttons, over
/// the whole width or, with [inBar], as small as a top bar needs them.
class _Controls extends StatelessWidget {
  const _Controls({required this.controller, this.inBar = false});

  final GameController controller;
  final bool inBar;

  /// The width of each speed's button in the bar.
  static const double _speedWidth = 46;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final paused = c.paused;
    final speeds = _speeds();
    return SizedBox(
      height: inBar ? 44 : 48,
      child: Row(
        mainAxisSize: inBar ? MainAxisSize.min : MainAxisSize.max,
        children: [
          IconControl(
            label: paused ? 'Play' : 'Pause',
            icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            primary: true,
            inBar: inBar,
            onPressed: paused ? c.resume : c.pause,
          ),
          const SizedBox(width: 8),
          IconControl(
            label: 'Step one move',
            icon: Icons.skip_next_rounded,
            inBar: inBar,
            onPressed: paused ? () => unawaited(c.step()) : null,
          ),
          const SizedBox(width: 8),
          if (inBar)
            SizedBox(width: 3 * _speedWidth, child: speeds)
          else
            Expanded(child: speeds),
        ],
      ),
    );
  }

  Widget _speeds() => Semantics(
    label: 'Speed',
    container: true,
    child: Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: inBar ? null : Border.all(color: AppColors.border),
      ),
      // In the low bar the border lies over the buttons, not around them.
      foregroundDecoration: inBar
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            )
          : null,
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in const [1.0, 2.0, 4.0])
            Expanded(
              child: _SpeedButton(
                speed: s,
                selected: controller.speed == s,
                onPressed: () => controller.setSpeed(s),
              ),
            ),
        ],
      ),
    ),
  );
}

class _SpeedButton extends StatelessWidget {
  const _SpeedButton({
    required this.speed,
    required this.selected,
    required this.onPressed,
  });

  final double speed;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final text = '${speed.round()}×';
    return Semantics(
      label: 'Speed $text',
      button: true,
      selected: selected,
      excludeSemantics: true,
      child: Material(
        color: selected ? AppColors.border : AppColors.surface,
        child: InkWell(
          onTap: onPressed,
          child: Center(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 14,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected ? AppColors.text : AppColors.muted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
