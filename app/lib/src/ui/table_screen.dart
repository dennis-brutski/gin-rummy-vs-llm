import 'dart:async';
import 'dart:math' as math;

import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../game/human_player.dart';
import '../models/model_catalog.dart';
import 'action_text.dart';
import 'hand_view.dart';
import 'playing_card.dart';
import 'seat_header.dart';
import 'theme.dart';

/// The table for a game against the Bot or an LLM: scores, the opponent's
/// seat, stock and discard pile, your hand and the actions you may take.
///
/// Only [GameController.humanLegal] actions are offered, so taps while the
/// opponent decides do nothing. [onHandOver] fires once per hand when the
/// phase becomes handOver or gameOver.
class TableScreen extends StatefulWidget {
  const TableScreen({
    super.key,
    required this.controller,
    this.showReasoningLive = false,
    required this.onHandOver,
  });

  final GameController controller;

  /// Shows the opponent's last reason during the hand.
  final bool showReasoningLive;
  final VoidCallback onHandOver;

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  engine.Card? _selected;
  int? _handOverFiredFor;

  GameController get _c => widget.controller;

  int get _you {
    final i = _c.seats.indexWhere((s) => s.player is HumanPlayer);
    return i < 0 ? 0 : i;
  }

  int get _ai => 1 - _you;

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
    unawaited(_c.start());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkHandOver();
    });
  }

  @override
  void didUpdateWidget(TableScreen old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _selected = null;
      _handOverFiredFor = null;
      unawaited(widget.controller.start());
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkHandOver();
      });
    }
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      final sel = _selected;
      if (sel != null && !_c.humanLegal.contains(engine.Discard(sel))) {
        _selected = null;
      }
    });
    _checkHandOver();
  }

  void _checkHandOver() {
    final s = _c.state;
    final over =
        s.phase == engine.Phase.handOver || s.phase == engine.Phase.gameOver;
    if (over && _handOverFiredFor != s.handNo) {
      _handOverFiredFor = s.handNo;
      widget.onHandOver();
    }
  }

  void _act(engine.Action a) {
    _c.act(a);
    setState(() => _selected = null);
  }

  void _select(engine.Card card) {
    if (!_c.humanLegal.contains(engine.Discard(card))) return;
    setState(() => _selected = _selected == card ? null : card);
  }

  @override
  Widget build(BuildContext context) {
    final s = _c.state;
    final legal = _c.humanLegal;
    final canSelect = legal.any((a) => a is engine.Discard);
    final ai = _c.seats[_ai];
    final reason = widget.showReasoningLive
        ? _c.lastDecision[_ai]?.reason
        : null;
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(you: s.scores[_you], ai: s.scores[_ai]),
              const SizedBox(height: 10),
              SeatHeader(
                name: playerLabel(ai.name),
                score: s.scores[_ai],
                isAi: true,
                thinking: _c.thinkingSeat == _ai ? _c.thinkingFor : null,
                reason: reason,
              ),
              const SizedBox(height: 8),
              _OpponentCards(count: s.hands[_ai].length),
              const SizedBox(height: 8),
              Expanded(
                child: _Centre(
                  stockCount: s.stock.length,
                  top: s.discardPile.isEmpty ? null : s.discardPile.last,
                  onStock: legal.contains(const engine.DrawStock())
                      ? () => _act(const engine.DrawStock())
                      : null,
                  onDiscardPile: legal.whereType<engine.TakeDiscard>().isEmpty
                      ? null
                      : () => _act(legal.whereType<engine.TakeDiscard>().first),
                  status: _status(s, legal),
                ),
              ),
              const SizedBox(height: 10),
              HandView(
                cards: s.hands[_you],
                selected: _selected,
                onTap: canSelect ? _select : null,
              ),
              const SizedBox(height: 10),
              _ActionBar(
                legal: legal,
                selected: _selected,
                onAct: _act,
                hint: canSelect ? 'Tap a card to discard' : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _status(engine.GameState s, List<engine.Action> legal) {
    final ai = playerLabel(_c.seats[_ai].name);
    if (s.phase == engine.Phase.handOver || s.phase == engine.Phase.gameOver) {
      return 'Hand over.';
    }
    var last = '';
    if (s.history.isNotEmpty && s.history.last.seat == _ai) {
      last = switch (s.history.last.action) {
        engine.Discard(:final card) =>
          '$ai ${_drew(s.history)}discarded $card. ',
        engine.PassUpcard() => '$ai passed. ',
        _ => '',
      };
    }
    if (s.turn != _you) return '$last$ai to play.';
    final prompt = switch (s.phase) {
      engine.Phase.upcard => 'Your turn: take the upcard or pass.',
      engine.Phase.draw => 'Your turn: draw a card.',
      _ => 'Your turn: discard a card.',
    };
    return '$last$prompt';
  }

  /// Where the opponent's last turn got its card, up to `and `. Only a card
  /// from the discard is named: the stock's is secret.
  String _drew(List<({int seat, engine.Action action})> history) =>
      switch (drawBeforeLastMove(history, _ai)) {
        engine.TakeDiscard(:final card) ||
        engine.TakeUpcard(:final card) => 'took $card from the discard and ',
        engine.DrawStock() => 'drew from the stock and ',
        _ => '',
      };
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.you, required this.ai});

  final int you;
  final int ai;

  @override
  Widget build(BuildContext context) {
    const score = TextStyle(
      fontFamily: 'Space Grotesk',
      fontSize: 22,
      fontWeight: FontWeight.w700,
    );
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          // Menu and hand history come with later screens; disabled until then.
          const _BarButton(tooltip: 'Menu', icon: Icons.menu_rounded),
          Expanded(
            child: Semantics(
              label: 'Game to 100, you $you, opponent $ai',
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    const Text(
                      'Game to 100',
                      style: TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 13,
                        letterSpacing: 1,
                        color: AppColors.muted,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text('$you', style: score.copyWith(color: AppColors.amber)),
                    const SizedBox(width: 8),
                    const Text(
                      '–',
                      style: TextStyle(fontSize: 16, color: AppColors.muted),
                    ),
                    const SizedBox(width: 8),
                    Text('$ai', style: score.copyWith(color: AppColors.teal)),
                  ],
                ),
              ),
            ),
          ),
          const _BarButton(
            tooltip: 'Hand history',
            icon: Icons.schedule_rounded,
          ),
        ],
      ),
    );
  }
}

/// A square, disabled top-bar button.
class _BarButton extends StatelessWidget {
  const _BarButton({required this.tooltip, required this.icon});

  final String tooltip;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: IconButton(
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: 20),
        color: AppColors.text,
        disabledColor: AppColors.muted,
        onPressed: null,
      ),
    );
  }
}

/// The opponent's cards, face down and overlapping.
class _OpponentCards extends StatelessWidget {
  const _OpponentCards({required this.count});

  final int count;

  static const double _w = 44;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final step = count < 2
            ? 0.0
            : math.min(18.0, (constraints.maxWidth - _w) / (count - 1));
        final width = _w + step * math.max(0, count - 1);
        return Center(
          child: SizedBox(
            width: width,
            height: _w * 74 / 52 + 10,
            child: Stack(
              children: [
                for (var i = 0; i < count; i++)
                  Positioned(
                    left: i * step,
                    top: 0,
                    child: const PlayingCard(
                      card: null,
                      faceUp: false,
                      width: _w,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The felt: stock and discard pile, and a line saying what happens.
class _Centre extends StatelessWidget {
  const _Centre({
    required this.stockCount,
    required this.top,
    required this.onStock,
    required this.onDiscardPile,
    required this.status,
  });

  final int stockCount;
  final engine.Card? top;
  final VoidCallback? onStock;
  final VoidCallback? onDiscardPile;
  final String status;

  static const double _w = 72;

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontSize: 12, color: AppColors.muted);
    final top = this.top;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _Pile(
                    label: 'Stock, $stockCount cards',
                    onTap: onStock,
                    caption: Text('Stock · $stockCount', style: label),
                    child: const PlayingCard(
                      card: null,
                      faceUp: false,
                      width: _w,
                    ),
                  ),
                  const SizedBox(width: 28),
                  _Pile(
                    label: top == null
                        ? 'Discard pile, empty'
                        : 'Discard pile, top $top',
                    onTap: onDiscardPile,
                    caption: const Text('Discard', style: label),
                    child: top == null
                        ? Container(
                            width: _w,
                            height: _w * 74 / 52 + 10,
                            padding: const EdgeInsets.only(top: 10),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppColors.border),
                              ),
                            ),
                          )
                        : Transform.rotate(
                            angle: 0.07,
                            child: PlayingCard(card: top, width: _w),
                          ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            status,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: AppColors.text),
          ),
        ],
      ),
    );
  }
}

class _Pile extends StatelessWidget {
  const _Pile({
    required this.label,
    required this.onTap,
    required this.caption,
    required this.child,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget caption;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      label: label,
      button: true,
      enabled: enabled,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                boxShadow: enabled
                    ? [
                        BoxShadow(
                          color: AppColors.amber.withValues(alpha: 0.35),
                          blurRadius: 14,
                        ),
                      ]
                    : null,
              ),
              child: child,
            ),
            const SizedBox(height: 6),
            caption,
          ],
        ),
      ),
    );
  }
}

/// The buttons for the human's legal actions, or a hint.
class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.legal,
    required this.selected,
    required this.onAct,
    required this.hint,
  });

  final List<engine.Action> legal;
  final engine.Card? selected;
  final ValueChanged<engine.Action> onAct;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final sel = selected;
    final primary = <(String, engine.Action)>[];
    final secondary = <(String, engine.Action)>[];
    for (final a in legal) {
      switch (a) {
        case engine.TakeUpcard(:final card) || engine.TakeDiscard(:final card):
          primary.add(('Take $card', a));
        case engine.PassUpcard():
          secondary.add(('Pass', a));
        case engine.DrawStock():
          secondary.add(('Draw from stock', a));
        case engine.BigGin():
          primary.add(('Big gin', a));
        case engine.Gin(:final discard) when discard == sel:
          primary.add(('Gin with $discard', a));
        case engine.Knock(:final discard) when discard == sel:
          primary.add(('Knock with $discard', a));
        case engine.Discard(:final card) when card == sel:
          secondary.add(('Discard $card', a));
        default:
          break;
      }
    }
    // With a single button for the selected card, it is the primary one.
    if (primary.isEmpty && sel != null && secondary.isNotEmpty) {
      primary.add(secondary.removeLast());
    }
    final buttons = [
      for (final (text, a) in primary)
        _button(text, () => onAct(a), filled: true),
      for (final (text, a) in secondary)
        _button(text, () => onAct(a), filled: false),
    ];
    if (buttons.isEmpty) {
      return SizedBox(
        height: 52,
        child: Center(
          child: Text(
            hint ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, color: AppColors.muted),
          ),
        ),
      );
    }
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          for (var i = 0; i < buttons.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            Expanded(child: buttons[i]),
          ],
        ],
      ),
    );
  }

  Widget _button(String text, VoidCallback onPressed, {required bool filled}) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        text,
        maxLines: 1,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    );
    const size = Size.fromHeight(52);
    const pad = EdgeInsets.symmetric(horizontal: 8);
    return filled
        ? FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: size,
              padding: pad,
              shape: shape,
            ),
            onPressed: onPressed,
            child: label,
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: size,
              padding: pad,
              shape: shape,
              backgroundColor: AppColors.surface,
            ),
            onPressed: onPressed,
            child: label,
          );
  }
}
