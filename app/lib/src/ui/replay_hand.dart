import 'dart:math' as math;

import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/hand_arrangement.dart';
import 'hand_layout.dart';
import 'hand_parts.dart';
import 'phone_layout.dart';
import 'playing_card.dart';
import 'thinking_chip.dart';
import 'theme.dart';

/// A player's line and hand in the replay: the best melds, then the loose
/// cards, face up, in up to two rows or, on a phone held sideways, in one. The
/// cards do nothing when tapped.
class ReplayHandView extends StatelessWidget {
  const ReplayHandView({
    super.key,
    required this.name,
    required this.isAi,
    required this.score,
    required this.cards,
    required this.cardWidth,
    this.accent,
    this.fresh,
    this.threw,
    this.better,
    this.thinking,
  });

  final String name;
  final bool isAi;
  final int score;
  final List<engine.Card> cards;
  final double cardWidth;

  /// The seat's colour, when two AIs are told apart by it.
  final Color? accent;

  /// The card just drawn: ringed and tagged `New`.
  final engine.Card? fresh;

  /// The card a costly move threw, and the one to throw instead: ringed and
  /// tagged `You threw` and `Better`, before [fresh]. The same card is only
  /// `You threw`.
  final engine.Card? threw;
  final engine.Card? better;

  static const _threwColor = AppColors.amber;
  static const _betterColor = AppColors.meldLine;

  /// How long the seat has been deciding, shown on its line; null when it is
  /// not.
  final Duration? thinking;

  /// The height of this view with cards [cardWidth] wide.
  static double heightOf(BuildContext context, double cardWidth) =>
      _SeatLine.heightOf(context) + _cardsHeight(context, cardWidth);

  static double _cardsHeight(BuildContext context, double cardWidth) =>
      isLandscapePhone(context)
      ? handRowHeight(context, cardWidth, single: true)
      : 2 * handRowHeight(context, cardWidth);

  @override
  Widget build(BuildContext context) {
    final arrangement = HandArrangement.sorted(cards);
    final groups = arrangement.groups;
    final rowHeight = handRowHeight(context, cardWidth);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _SeatLine(
          name: name,
          isAi: isAi,
          score: score,
          deadwood: arrangement.deadwoodPoints,
          accent: accent,
          thinking: thinking,
        ),
        SizedBox(
          height: _cardsHeight(context, cardWidth),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final layout = layoutHand(
                groups,
                width: constraints.maxWidth,
                cardWidth: cardWidth,
                oneRow: isLandscapePhone(context),
                centred: false,
              );
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final l in layout.labels)
                    Positioned(
                      left: l.x,
                      top:
                          l.row * rowHeight +
                          cardHeight(cardWidth) +
                          cardLift +
                          3,
                      width: l.width,
                      child: GroupLabel(group: groups[l.group]),
                    ),
                  for (final c in layout.cards)
                    Positioned(
                      left: c.x,
                      top: c.row * rowHeight,
                      child: _card(c.card),
                    ),
                  // Above all cards, as they are wider than what the next
                  // card leaves free; at two edges, so that they never meet.
                  for (final c in layout.cards)
                    if (c.card == threw)
                      _tag(
                        const CardTag('You threw', color: _threwColor),
                        x: c.x,
                        top: c.row * rowHeight + cardLift - newTagAbove,
                      )
                    else if (c.card == better)
                      _tag(
                        const CardTag('Better', color: _betterColor),
                        x: c.x,
                        top:
                            c.row * rowHeight +
                            cardLift +
                            cardHeight(cardWidth) -
                            _tagHeight,
                      ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  static const double _tagHeight = 20;

  /// [tag] over the middle of the card at [x], as wide as it needs to be.
  Widget _tag(Widget tag, {required double x, required double top}) =>
      Positioned(
        left: x,
        top: top,
        width: cardWidth,
        height: _tagHeight,
        child: ExcludeSemantics(
          child: OverflowBox(
            minWidth: 0,
            maxWidth: double.infinity,
            child: tag,
          ),
        ),
      );

  Widget _card(engine.Card card) {
    final (value, ring) = card == threw
        ? ('You threw', _threwColor)
        : card == better
        ? ('Better', _betterColor)
        : (card == fresh ? 'New' : null, null);
    return Semantics(
      label: card.toString(),
      value: value,
      excludeSemantics: true,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          PlayingCard(card: card, width: cardWidth),
          if (ring != null)
            Positioned(
              left: 0,
              top: cardLift,
              child: Container(
                width: cardWidth,
                height: cardHeight(cardWidth),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(cardWidth * 0.15),
                  border: Border.all(color: ring, width: 3),
                ),
              ),
            )
          else if (value != null)
            Positioned(
              left: 0,
              top: cardLift,
              child: NewCardMark(width: cardWidth),
            ),
        ],
      ),
    );
  }
}

/// Who holds the hand, the score, the thinking chip while it decides and the
/// deadwood, on one line.
class _SeatLine extends StatelessWidget {
  const _SeatLine({
    required this.name,
    required this.isAi,
    required this.score,
    required this.deadwood,
    required this.accent,
    required this.thinking,
  });

  final String name;
  final bool isAi;
  final int score;
  final int deadwood;
  final Color? accent;
  final Duration? thinking;

  /// Larger text would leave no room for the name.
  static const double _maxScale = 1.6;

  static double heightOf(BuildContext context) => math.max(
    32,
    MediaQuery.textScalerOf(context)
            .clamp(maxScaleFactor: _maxScale)
            .scale(16) *
        1.4,
  );

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 13, color: AppColors.muted);
    // The most of the line each part may take: the chip needs room too.
    final (scoreShare, deadwoodShare) = thinking == null
        ? (0.3, 0.45)
        : (0.24, 0.34);
    return SizedBox(
      height: heightOf(context),
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: _maxScale,
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              Icon(
                isAi ? Icons.smart_toy_outlined : Icons.person_outline,
                size: 20,
                color: accent ?? (isAi ? AppColors.teal : AppColors.amber),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'Space Grotesk',
                          fontWeight: FontWeight.w600,
                          fontSize: 16,
                          color: AppColors.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _fitted(
                      constraints.maxWidth * scoreShare,
                      Text(
                        'Score $score',
                        maxLines: 1,
                        style: accent == null
                            ? small
                            : small.copyWith(
                                color: accent,
                                fontWeight: FontWeight.w600,
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              if (thinking case final t?) ...[
                const SizedBox(width: 8),
                _fitted(
                  constraints.maxWidth * 0.22,
                  ThinkingChip(t, compact: true),
                ),
              ],
              const SizedBox(width: 8),
              _fitted(
                constraints.maxWidth * deadwoodShare,
                Text.rich(
                  TextSpan(
                    text: 'Deadwood ',
                    children: [
                      TextSpan(
                        text: '$deadwood',
                        style: const TextStyle(
                          color: AppColors.amber,
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  style: small,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// [child], made smaller when it is wider than [maxWidth].
  static Widget _fitted(double maxWidth, Widget child) => ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxWidth),
    child: FittedBox(fit: BoxFit.scaleDown, child: child),
  );
}
