import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/hand_arrangement.dart';
import 'hand_layout.dart';
import 'playing_card.dart';
import 'theme.dart';

/// Moves [card] next to [beside]: after it when [after], else before it.
typedef CardMove = void Function(
  engine.Card card, {
  required engine.Card beside,
  required bool after,
});

/// Your hand in your order: up to two rows of groups, each labelled `Set`,
/// `Run` or `Loose`, the drawn card ringed and tagged `New`.
///
/// A tap reports the card through [onTap]. A dragged card dropped on another
/// goes before or after it ([onMove]); dropped on the [discardPile] it is
/// reported through [onDropOnDiscard]; anywhere else it goes back.
class ArrangedHand extends StatefulWidget {
  const ArrangedHand({
    super.key,
    required this.arrangement,
    this.selected,
    this.moving = false,
    required this.cardWidth,
    this.drawnFrom,
    this.discardPile,
    required this.onTap,
    required this.onMove,
    required this.onDropOnDiscard,
  });

  final HandArrangement arrangement;
  final engine.Card? selected;

  /// Whether the [selected] card waits for the card it should follow.
  final bool moving;
  final double cardWidth;

  /// The global rectangle of the pile the new card came from.
  final Rect? drawnFrom;

  /// The global rectangle of the discard pile.
  final Rect? discardPile;
  final ValueChanged<engine.Card> onTap;
  final CardMove onMove;
  final ValueChanged<engine.Card> onDropOnDiscard;

  @override
  State<ArrangedHand> createState() => _ArrangedHandState();
}

/// The space above a card that [PlayingCard] keeps for lifting it.
const double _lift = 10;

/// How long a card takes to its new place.
const Duration _slide = Duration(milliseconds: 380);

/// Pixels the discard pile is grown by for a drop.
const double _pileSlack = 24;

class _ArrangedHandState extends State<ArrangedHand> {
  engine.Card? _dragged;
  Offset _dragAt = Offset.zero; // the dragged card's top left, local
  Offset _cardStart = Offset.zero;
  Offset _fingerStart = Offset.zero; // global

  /// Where newly drawn cards are shown for their first frame, local.
  final Map<engine.Card, Offset> _enterFrom = {};

  double get _cardHeight => widget.cardWidth * 74 / 52;
  double get _slotHeight => _cardHeight + _lift;

  double _labelHeight(BuildContext context) =>
      4 + MediaQuery.textScalerOf(context).scale(11) * 1.3;

  double _rowHeight(BuildContext context) =>
      _slotHeight + _labelHeight(context) + 6;

  @override
  void didUpdateWidget(ArrangedHand old) {
    super.didUpdateWidget(old);
    // A card that left the hand mid-drag lost its recognizer: no end comes.
    if (!widget.arrangement.cards.contains(_dragged)) _dragged = null;
    final fresh = widget.arrangement.fresh;
    final from = widget.drawnFrom;
    if (fresh == null ||
        from == null ||
        old.arrangement.cards.contains(fresh) ||
        MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached) return;
    _enterFrom[fresh] =
        box.globalToLocal(from.topLeft) - const Offset(0, _lift);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(_enterFrom.clear);
    });
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final rowHeight = _rowHeight(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final a = widget.arrangement;
        final layout = layoutHand(
          a.groups,
          width: width,
          cardWidth: widget.cardWidth,
        );
        final height = rowHeight * (layout.rows < 1 ? 1 : layout.rows);
        final cards = <Widget>[];
        Widget? dragged;
        for (final c in layout.cards) {
          final at = Offset(c.x, c.row * rowHeight);
          final isDragged = c.card == _dragged;
          final enter = _enterFrom[c.card];
          final pos = isDragged ? _dragAt : enter ?? at;
          final child = AnimatedPositioned(
            key: ValueKey(c.card),
            duration: still || isDragged || enter != null
                ? Duration.zero
                : _slide,
            curve: Curves.easeOutCubic,
            left: pos.dx,
            top: pos.dy,
            child: _HandCard(
              card: c.card,
              width: widget.cardWidth,
              selected: c.card == widget.selected,
              fresh: c.card == a.fresh,
              onTap: () => widget.onTap(c.card),
              onDragStart: (finger) => _start(c.card, at, finger),
              onDragUpdate: _update,
              onDragEnd: () => _end(layout, rowHeight, width, height),
              onDragCancel: _cancel,
            ),
          );
          if (isDragged) {
            dragged = child;
          } else {
            cards.add(child);
          }
        }
        return SizedBox(
          width: width,
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final l in layout.labels)
                Positioned(
                  key: ValueKey('label-${l.group}-${l.row}'),
                  left: l.x,
                  top: l.row * rowHeight + _slotHeight + 3,
                  width: l.width,
                  child: _GroupLabel(group: a.groups[l.group]),
                ),
              ...cards,
              ?dragged,
            ],
          ),
        );
      },
    );
  }

  void _start(engine.Card card, Offset at, Offset finger) {
    setState(() {
      _dragged = card;
      _cardStart = at;
      _dragAt = at;
      _fingerStart = finger;
    });
  }

  void _update(Offset finger) {
    if (_dragged == null) return;
    setState(() => _dragAt = _cardStart + (finger - _fingerStart));
  }

  void _cancel() => setState(() => _dragged = null);

  void _end(HandLayout layout, double rowHeight, double width, double height) {
    final card = _dragged;
    if (card == null) return;
    setState(() => _dragged = null);
    final w = widget.cardWidth;
    final h = _cardHeight;
    final centre = _dragAt + Offset(w / 2, _lift + h / 2);

    final box = context.findRenderObject();
    final pile = widget.discardPile;
    if (pile != null && box is RenderBox && box.attached) {
      if (pile.inflate(_pileSlack).contains(box.localToGlobal(centre))) {
        widget.onDropOnDiscard(card);
        return;
      }
    }
    if (centre.dy < -h / 2 ||
        centre.dy > height + h / 2 ||
        centre.dx < -h / 2 ||
        centre.dx > width + h / 2) {
      return;
    }
    if (!widget.arrangement.cards.contains(card)) return;
    engine.Card? best;
    var bestX = 0.0;
    var dist = double.infinity;
    for (final c in layout.cards) {
      if (c.card == card) continue;
      final cx = c.x + w / 2;
      final cy = c.row * rowHeight + _lift + h / 2;
      final d = (cx - centre.dx).abs() + 3 * (cy - centre.dy).abs();
      if (d < dist) {
        dist = d;
        best = c.card;
        bestX = cx;
      }
    }
    if (best == null) return;
    widget.onMove(card, beside: best, after: centre.dx > bestX);
  }
}

/// One card of the hand, with the ring and tag of a new card.
class _HandCard extends StatelessWidget {
  const _HandCard({
    required this.card,
    required this.width,
    required this.selected,
    required this.fresh,
    required this.onTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  final engine.Card card;
  final double width;
  final bool selected;
  final bool fresh;
  final VoidCallback onTap;
  final ValueChanged<Offset> onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onDragCancel;

  @override
  Widget build(BuildContext context) {
    final height = width * 74 / 52;
    final top = selected ? 0.0 : _lift;
    return Semantics(
      label: card.toString(),
      value: fresh ? 'New' : null,
      button: true,
      selected: selected,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTap: onTap,
        onPanStart: (d) => onDragStart(d.globalPosition),
        onPanUpdate: (d) => onDragUpdate(d.globalPosition),
        onPanEnd: (_) => onDragEnd(),
        onPanCancel: onDragCancel,
        child: SizedBox(
          width: width,
          height: height + _lift,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              PlayingCard(card: card, width: width, selected: selected),
              if (fresh) ...[
                Positioned(
                  left: 0,
                  top: top,
                  child: IgnorePointer(
                    child: Container(
                      key: const ValueKey('arranged-hand-new-ring'),
                      width: width,
                      height: height,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(width * 0.15),
                        border: Border.all(color: AppColors.amber, width: 3),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: top - 9,
                  child: const IgnorePointer(child: Center(child: _NewTag())),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _NewTag extends StatelessWidget {
  const _NewTag();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: AppColors.amber,
        borderRadius: BorderRadius.circular(999),
      ),
      child: const Text(
        'New',
        maxLines: 1,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: 12,
          height: 1.3,
          fontWeight: FontWeight.w600,
          color: AppColors.onAmber,
        ),
      ),
    );
  }
}

/// `Set` or `Run` in green, or `Loose`, under a line.
class _GroupLabel extends StatelessWidget {
  const _GroupLabel({required this.group});

  final List<engine.Card> group;

  @override
  Widget build(BuildContext context) {
    final meld = engine.isMeld(group);
    final run = meld && group.every((c) => c.suit == group.first.suit);
    return Container(
      padding: const EdgeInsets.only(top: 1),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: meld ? AppColors.meldLine : AppColors.looseLine,
            width: 3,
          ),
        ),
      ),
      child: Text(
        meld
            ? run
                  ? 'Run'
                  : 'Set'
            : 'Loose',
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.clip,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          letterSpacing: 0.4,
          color: meld ? AppColors.meldLabel : AppColors.muted,
        ),
      ),
    );
  }
}
