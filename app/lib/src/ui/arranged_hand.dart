import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/hand_arrangement.dart';
import '../models/move_chances.dart';
import 'hand_layout.dart';
import 'hand_parts.dart';
import 'move_chance_chip.dart';
import 'playing_card.dart';
import 'theme.dart';

/// Moves [card] next to [beside]: after it when [after], else before it.
typedef CardMove = void Function(
  engine.Card card, {
  required engine.Card beside,
  required bool after,
});

/// Your hand in your order: up to two rows of groups, or with [oneRow] a
/// single centred one, each group labelled `Set`, `Run` or `Loose`, the drawn
/// card ringed and tagged `New`.
///
/// A tap reports the card through [onTap]. A dragged card dropped on another
/// goes before or after it ([onMove]); dropped on the [discardPile] it is
/// reported through [onDropOnDiscard]; anywhere else it goes back.
///
/// With [guesses], each card carries a chip with its chance in whole percent;
/// with [moveChances], a chip on its upper edge with how likely the Level 1 bot
/// is to discard it.
class ArrangedHand extends StatefulWidget {
  const ArrangedHand({
    super.key,
    required this.arrangement,
    this.selected,
    this.moving = false,
    required this.cardWidth,
    this.oneRow = false,
    this.drawnFrom,
    this.discardPile,
    this.guesses,
    this.moveChances,
    required this.onTap,
    required this.onMove,
    required this.onDropOnDiscard,
  });

  final HandArrangement arrangement;
  final engine.Card? selected;

  /// Whether the [selected] card waits for the card it should follow.
  final bool moving;
  final double cardWidth;

  /// Whether all cards make one row, however many they are.
  final bool oneRow;

  /// The global rectangle of the pile the new card came from.
  final Rect? drawnFrom;

  /// The global rectangle of the discard pile.
  final Rect? discardPile;

  /// For each card, the chance (0 to 1) that the opponent thinks you hold it;
  /// null shows no chips.
  final Map<engine.Card, double>? guesses;

  /// For each card, how likely the Level 1 bot is to only discard it; null
  /// shows no chips.
  final Map<engine.Card, MoveChance>? moveChances;
  final ValueChanged<engine.Card> onTap;
  final CardMove onMove;
  final ValueChanged<engine.Card> onDropOnDiscard;

  /// How far a chip of [moveChances] reaches above a hand in one row at most:
  /// that of a new card, lifted.
  static const double chipAbove =
      newTagAbove + MoveChanceChip.height - _chipOverTag;

  @override
  State<ArrangedHand> createState() => _ArrangedHandState();
}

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

  double get _cardHeight => cardHeight(widget.cardWidth);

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
        box.globalToLocal(from.topLeft) - const Offset(0, cardLift);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(_enterFrom.clear);
    });
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final rowHeight = handRowHeight(
      context,
      widget.cardWidth,
      single: widget.oneRow,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final a = widget.arrangement;
        final layout = layoutHand(
          a.groups,
          width: width,
          cardWidth: widget.cardWidth,
          oneRow: widget.oneRow,
        );
        final height = rowHeight * (layout.rows < 1 ? 1 : layout.rows);
        final cards = <Widget>[];
        Widget? dragged;
        for (final (i, c) in layout.cards.indexed) {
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
              guess: widget.guesses?[c.card],
              moveChance: widget.moveChances?[c.card],
              chipOverTag: widget.oneRow ? _chipOverTag : -1,
              visibleWidth: isDragged
                  ? widget.cardWidth
                  : _visibleWidth(layout, i, widget.cardWidth),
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
                  top: l.row * rowHeight + _cardHeight + cardLift + 3,
                  width: l.width,
                  child: GroupLabel(group: a.groups[l.group]),
                ),
              ...cards,
              ?dragged,
            ],
          ),
        );
      },
    );
  }

  /// How much of card [i] the next card of its row leaves visible.
  static double _visibleWidth(HandLayout layout, int i, double cardWidth) {
    if (i + 1 >= layout.cards.length) return cardWidth;
    final c = layout.cards[i];
    final next = layout.cards[i + 1];
    if (next.row != c.row) return cardWidth;
    return (next.x - c.x).clamp(0.0, cardWidth);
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
    final centre = _dragAt + Offset(w / 2, cardLift + h / 2);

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
      final cy = c.row * rowHeight + cardLift + h / 2;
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

/// One card of the hand, with the ring and tag of a new card, and the chip of
/// the opponent's [guess] centred on the [visibleWidth] the next card leaves.
class _HandCard extends StatelessWidget {
  const _HandCard({
    required this.card,
    required this.width,
    required this.selected,
    required this.fresh,
    required this.guess,
    required this.moveChance,
    required this.chipOverTag,
    required this.visibleWidth,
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
  final double? guess;
  final MoveChance? moveChance;

  /// How far the [moveChance] of a new card reaches down over its `New` tag;
  /// negative leaves a gap.
  final double chipOverTag;
  final double visibleWidth;
  final VoidCallback onTap;
  final ValueChanged<Offset> onDragStart;
  final ValueChanged<Offset> onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onDragCancel;

  @override
  Widget build(BuildContext context) {
    final height = cardHeight(width);
    final top = selected ? 0.0 : cardLift;
    final chance = guess;
    final percent = chance == null ? null : '${(chance * 100).round()}%';
    final moveChance = this.moveChance;
    final value = [
      if (fresh) 'New',
      if (percent != null) 'opponent guesses $percent',
      ?moveChance?.semantics,
    ].join(', ');
    return Semantics(
      label: card.toString(),
      value: value.isEmpty ? null : value,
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
          height: height + cardLift,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              PlayingCard(card: card, width: width, selected: selected),
              if (fresh)
                Positioned(
                  left: 0,
                  top: top,
                  child: NewCardMark(width: width),
                ),
              // Above the ring, which would cross the number.
              if (percent != null)
                AnimatedPositioned(
                  key: const ValueKey('guess'),
                  // As the card lifts in PlayingCard.
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOut,
                  left: 0,
                  width: visibleWidth,
                  height: _GuessChip.height,
                  top: top + height - _GuessChip.height + _GuessChip.below,
                  child: OverflowBox(
                    maxWidth: double.infinity,
                    child: _GuessChip(percent),
                  ),
                ),
              if (moveChance != null)
                AnimatedPositioned(
                  key: const ValueKey('move-chance'),
                  duration: const Duration(milliseconds: 150),
                  curve: Curves.easeOut,
                  left: 0,
                  width: visibleWidth,
                  height: MoveChanceChip.height,
                  // Over the upper edge, clear of the rank; on a new card
                  // at its New tag, clear of a lifted next card.
                  top: fresh
                      ? top - newTagAbove - MoveChanceChip.height + chipOverTag
                      : top - MoveChanceChip.height + _moveChanceOverlap,
                  child: OverflowBox(
                    maxWidth: double.infinity,
                    child: MoveChanceChip(
                      moveChance,
                      boxKey: const ValueKey('arranged-hand-move-chance'),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// How far the Level 1 bot's chip reaches down over the card's upper edge.
const double _moveChanceOverlap = 4;

/// How far the chip of a new card reaches down over its `New` tag in one row,
/// where the height is short. The tag's text stays clear.
const double _chipOverTag = 3;

/// The opponent's guess of a card, such as `37%`, on the card's lower edge.
class _GuessChip extends StatelessWidget {
  const _GuessChip(this.percent);

  final String percent;

  static const double height = 18;

  /// How far the chip reaches below the card.
  static const double below = 3;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        key: const ValueKey('arranged-hand-guess'),
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(height / 2),
          border: Border.all(color: AppColors.teal, width: 1),
        ),
        child: Text(
          percent,
          maxLines: 1,
          softWrap: false,
          textScaler: TextScaler.noScaling,
          style: const TextStyle(
            fontSize: 12,
            height: 1,
            fontWeight: FontWeight.w600,
            color: AppColors.teal,
          ),
        ),
      ),
    );
  }
}
