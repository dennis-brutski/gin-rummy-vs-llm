import 'dart:async';

import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../models/model_catalog.dart';
import 'action_text.dart';
import 'icon_control.dart';
import 'replay_hand.dart';
import 'replay_hands.dart';
import 'replay_panel.dart';
import 'replay_table.dart';
import 'screen_header.dart';
import 'theme.dart';

/// Watching two players (LLMs, or an LLM and a bot) play, laid out as Replay:
/// both hands face up and between them the piles and the latest move (with
/// the turn's draw, its time and reason); `Pause`/`Play`, `Step`, speed, and
/// the match's speed and illegal / fallback counts.
///
/// The game runs only while it is watched: leaving the screen or sending the
/// app to the background pauses it. The caller owns [controller], handles the
/// end of a hand and keeps the screen awake.
class SpectatorScreen extends StatefulWidget {
  const SpectatorScreen({
    super.key,
    required this.controller,
    required this.catalog,
  });

  final GameController controller;

  /// Names the seats.
  final ModelCatalog catalog;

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

  /// The players as [describeStep] names them.
  List<String> get _players => [for (final s in _c.seats) s.id];

  @override
  Widget build(BuildContext context) {
    final s = _c.state;
    final stats = MoveStats(
      _c.decisions.map((d) => DecisionOutcome.of(d.decision)),
    );
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenHeader(
                'Match · Hand ${s.handNo}',
                trailing: _LiveChip(paused: _c.paused),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ReplayTable(
                  top: (w) => _handOf(0, w),
                  panel: _panel(),
                  bottom: (w) => _handOf(1, w),
                ),
              ),
              const SizedBox(height: 8),
              _Controls(controller: _c),
              const SizedBox(height: 10),
              Text(
                'Move ${stats.moves} · '
                '${stats.meanSeconds.toStringAsFixed(1)}s/move · '
                'illegal ${stats.illegal} / ${stats.fallbacks} fallback',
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

  ReplayHandView _handOf(int seat, double cardWidth) {
    final last = _c.steps.last;
    return ReplayHandView(
      name: widget.catalog.label(_players[seat]),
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
  /// time and its reason.
  ReplayPanel _panel() {
    final steps = _c.steps;
    final last = steps.last;
    final seat = last.seat;
    final (:move, :reason) = describeStep(
      last,
      _players,
      widget.catalog,
      drew: seat == null ? null : drawBeforeLastMove(steps, seat),
    );
    final decision = last.decision;
    final DecisionOutcome(:seconds, :fallback) = decision == null
        ? (seconds: null, fallback: false)
        : DecisionOutcome.of(decision);
    final s = last.state;
    return ReplayPanel(
      stock: s.stock.length,
      discard: s.discardPile.lastOrNull,
      move: [
        move,
        if (seconds != null) '${seconds.toStringAsFixed(1)} s',
        if (fallback) 'fallback',
      ].join(' · '),
      reason: reason,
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

/// `Pause`/`Play`, `Step one move` (while paused) and the speed buttons.
class _Controls extends StatelessWidget {
  const _Controls({required this.controller});

  final GameController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final paused = c.paused;
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          IconControl(
            label: paused ? 'Play' : 'Pause',
            icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            primary: true,
            onPressed: paused ? c.resume : c.pause,
          ),
          const SizedBox(width: 8),
          IconControl(
            label: 'Step one move',
            icon: Icons.skip_next_rounded,
            onPressed: paused ? () => unawaited(c.step()) : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              label: 'Speed',
              container: true,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in const [1.0, 2.0, 4.0])
                      Expanded(
                        child: _SpeedButton(
                          speed: s,
                          selected: c.speed == s,
                          onPressed: () => c.setSpeed(s),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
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
