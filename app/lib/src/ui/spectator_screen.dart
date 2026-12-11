import 'dart:async';

import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../models/model_catalog.dart';
import 'action_text.dart';
import 'hand_result_screen.dart';
import 'hand_view.dart';
import 'playing_card.dart';
import 'seat_header.dart';
import 'theme.dart';

/// Watching two players (LLMs, or an LLM and the Bot) play: both hands face
/// up, each seat's last reason and move, `Pause`/`Play`, `Step`, speed, and
/// the match's speed and illegal / fallback counts.
///
/// The game runs only while it is watched: leaving the screen or sending the
/// app to the background pauses it. A finished hand shows the hand result,
/// which continues by itself after 3 s unless the game is paused. The
/// caller owns [controller] and keeps the screen awake.
class SpectatorScreen extends StatefulWidget {
  const SpectatorScreen({super.key, required this.controller});

  final GameController controller;

  @override
  State<SpectatorScreen> createState() => _SpectatorScreenState();
}

class _SpectatorScreenState extends State<SpectatorScreen>
    with WidgetsBindingObserver {
  static const _autoNext = Duration(seconds: 3);

  GameController get _c => widget.controller;
  int? _handOverShownFor;
  bool _resultOpen = false;
  Timer? _autoNextTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c.addListener(_changed);
    unawaited(_c.start());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkHandOver();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoNextTimer?.cancel();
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
    _checkHandOver();
  }

  void _checkHandOver() {
    final s = _c.state;
    final over =
        s.phase == engine.Phase.handOver || s.phase == engine.Phase.gameOver;
    if (!over || _handOverShownFor == s.handNo) return;
    _handOverShownFor = s.handNo;
    _showResult(gameOver: s.phase == engine.Phase.gameOver);
  }

  void _showResult({required bool gameOver}) {
    final nav = Navigator.of(context);
    _resultOpen = true;
    unawaited(
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => PopScope(
            canPop: false,
            child: HandResultScreen(
              controller: _c,
              onNext: () => _next(nav),
              onHome: () {
                _resultOpen = false;
                _autoNextTimer?.cancel();
                nav.popUntil((r) => r.isFirst);
              },
            ),
          ),
        ),
      ),
    );
    if (!gameOver && !_c.paused) {
      _autoNextTimer = Timer(_autoNext, () {
        if (mounted && !_c.paused) _next(nav);
      });
    }
  }

  /// Leaves the hand result for the next hand, once.
  void _next(NavigatorState nav) {
    if (!_resultOpen) return;
    _resultOpen = false;
    _autoNextTimer?.cancel();
    nav.pop();
    unawaited(_c.nextHand());
  }

  @override
  Widget build(BuildContext context) {
    final s = _c.state;
    final stats = _MatchStats(_c.decisions);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(
                handNo: s.handNo,
                stock: s.stock.length,
                paused: _c.paused,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final seat in [0, 1]) ...[
                        _SeatPanel(
                          seat: seat,
                          name: playerLabel(_c.seats[seat].name),
                          score: s.scores[seat],
                          cards: s.hands[seat],
                          thinking: _c.thinkingSeat == seat
                              ? _c.thinkingFor
                              : null,
                          secPerMove: stats.secPerMove(seat),
                          last: _c.lastDecision[seat],
                        ),
                        const SizedBox(height: 12),
                      ],
                      _Piles(
                        stock: s.stock.length,
                        discard: s.discardPile.isEmpty
                            ? null
                            : s.discardPile.last,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _Controls(controller: _c),
              const SizedBox(height: 10),
              Text(
                'Move ${stats.moves} · '
                '${stats.secPerMove().toStringAsFixed(1)}s/move · '
                'illegal ${stats.illegal} / ${stats.fallback} fallback',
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
}

/// Counts from the decisions' meta (`valid`, `fallback`, `latency_ms`).
class _MatchStats {
  _MatchStats(this.decisions);

  final List<({int seat, engine.Decision decision})> decisions;

  int get moves => decisions.length;

  int get illegal =>
      decisions.where((d) => d.decision.meta['valid'] == false).length;

  int get fallback =>
      decisions.where((d) => d.decision.meta['fallback'] == true).length;

  /// Mean seconds per timed decision, of [seat] or of both seats.
  double secPerMove([int? seat]) {
    final ms = [
      for (final d in decisions)
        if (seat == null || d.seat == seat) ?_latencyMs(d.decision),
    ];
    if (ms.isEmpty) return 0;
    return ms.reduce((a, b) => a + b) / ms.length / 1000;
  }
}

/// The decision's `latency_ms.total`; null for an untimed one (the Bot).
int? _latencyMs(engine.Decision d) {
  final latency = d.meta['latency_ms'];
  if (latency is! Map) return null;
  final total = latency['total'];
  return total is int ? total : null;
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.handNo,
    required this.stock,
    required this.paused,
  });

  final int handNo;
  final int stock;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Semantics(
            label: 'Back',
            button: true,
            excludeSemantics: true,
            child: SizedBox(
              width: 44,
              height: 44,
              child: IconButton.outlined(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded, size: 20),
                style: IconButton.styleFrom(
                  backgroundColor: AppColors.surface,
                  foregroundColor: AppColors.text,
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  'Match · Hand $handNo',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Space Grotesk',
                    fontWeight: FontWeight.w600,
                    fontSize: 16,
                    color: AppColors.text,
                  ),
                ),
                Text(
                  'Stock $stock',
                  maxLines: 1,
                  style: const TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ],
            ),
          ),
          Container(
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
          ),
        ],
      ),
    );
  }
}

/// A seat: name, score and thinking chip, its hand face up, and a teal
/// bubble with its last reason and move.
class _SeatPanel extends StatelessWidget {
  const _SeatPanel({
    required this.seat,
    required this.name,
    required this.score,
    required this.cards,
    required this.thinking,
    required this.secPerMove,
    required this.last,
  });

  final int seat;
  final String name;
  final int score;
  final List<engine.Card> cards;
  final Duration? thinking;
  final double secPerMove;
  final engine.Decision? last;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: seat == 0
              ? AppColors.border
              : AppColors.teal.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SeatHeader(
            name: name,
            score: score,
            accent: seat == 0 ? AppColors.amber : AppColors.teal,
            thinking: thinking,
          ),
          const SizedBox(height: 8),
          HandView(
            cards: cards,
            title: 'Hand · ${secPerMove.toStringAsFixed(1)} s/move',
          ),
          const SizedBox(height: 8),
          _ReasonBubble(name: name, decision: last),
        ],
      ),
    );
  }
}

class _ReasonBubble extends StatelessWidget {
  const _ReasonBubble({required this.name, required this.decision});

  final String name;
  final engine.Decision? decision;

  @override
  Widget build(BuildContext context) {
    final d = decision;
    final reason = d?.reason;
    final String text;
    final String? move;
    if (d == null) {
      text = 'No move yet';
      move = null;
    } else {
      text = reason == null || reason.isEmpty ? 'No reason given' : '“$reason”';
      final ms = _latencyMs(d);
      move = [
        describeAction(d.action),
        if (ms != null) '${(ms / 1000).toStringAsFixed(1)} s',
        if (d.meta['fallback'] == true) 'fallback',
      ].join(' · ');
    }
    return Semantics(
      label: '$name: $text${move == null ? '' : ', $move'}',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.ground,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.teal.withValues(alpha: 0.25)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                Icons.chat_bubble_outline_rounded,
                size: 16,
                color: AppColors.teal,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: AppColors.teal,
                    ),
                  ),
                  if (move != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        move,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Piles extends StatelessWidget {
  const _Piles({required this.stock, required this.discard});

  final int stock;
  final engine.Card? discard;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _Pile(
          caption: 'Stock',
          child: Semantics(
            label: 'Stock, $stock cards',
            excludeSemantics: true,
            child: const PlayingCard(card: null, faceUp: false, width: 46),
          ),
        ),
        const SizedBox(width: 22),
        _Pile(
          caption: 'Discard',
          child: discard == null
              ? Semantics(
                  label: 'Discard pile, empty',
                  excludeSemantics: true,
                  child: Container(
                    width: 46,
                    height: 46 * 74 / 52,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: AppColors.border),
                    ),
                  ),
                )
              : PlayingCard(card: discard, width: 46),
        ),
      ],
    );
  }
}

class _Pile extends StatelessWidget {
  const _Pile({required this.caption, required this.child});

  final String caption;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        const SizedBox(height: 4),
        Text(
          caption,
          style: const TextStyle(fontSize: 11, color: AppColors.muted),
        ),
      ],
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
          _IconControl(
            label: paused ? 'Play' : 'Pause',
            icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            primary: true,
            onPressed: paused ? c.resume : c.pause,
          ),
          const SizedBox(width: 8),
          _IconControl(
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

class _IconControl extends StatelessWidget {
  const _IconControl({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      enabled: onPressed != null,
      excludeSemantics: true,
      child: SizedBox(
        width: 52,
        height: 48,
        child: IconButton(
          onPressed: onPressed,
          icon: Icon(icon, size: 22),
          style: IconButton.styleFrom(
            backgroundColor: primary ? AppColors.amber : AppColors.surface,
            foregroundColor: primary ? AppColors.onAmber : AppColors.text,
            disabledBackgroundColor: AppColors.surface,
            disabledForegroundColor: AppColors.muted,
            side: primary ? null : const BorderSide(color: AppColors.border),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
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
