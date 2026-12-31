import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

// What a hand in rows of groups is made of, on the play table and in the
// replay.

/// The space above a card that `PlayingCard` keeps for lifting it.
const double cardLift = 10;

/// The height of a card [width] wide, without the [cardLift] above it.
double cardHeight(double width) => width * 74 / 52;

/// The height of one row of a hand: the cards [cardWidth] wide with the space
/// to lift them, the group labels and the gap below, which a [single] row does
/// without.
double handRowHeight(
  BuildContext context,
  double cardWidth, {
  bool single = false,
}) {
  final label = 4 + MediaQuery.textScalerOf(context).scale(11) * 1.3;
  return cardHeight(cardWidth) + cardLift + label + (single ? 0 : 6);
}

/// How far above a new card's upper edge its `New` tag starts.
const double newTagAbove = 9;

/// The amber ring around a new card [width] wide, and its `New` tag on the
/// upper edge. Lies over the card and lets taps through.
class NewCardMark extends StatelessWidget {
  const NewCardMark({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            key: const ValueKey('arranged-hand-new-ring'),
            width: width,
            height: cardHeight(width),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(width * 0.15),
              border: Border.all(color: AppColors.amber, width: 3),
            ),
          ),
          const Positioned(
            left: 0,
            right: 0,
            top: -newTagAbove,
            child: Center(child: CardTag('New')),
          ),
        ],
      ),
    );
  }
}

/// A word on a card, such as `New`. It keeps its size at any text scale.
class CardTag extends StatelessWidget {
  const CardTag(this.text, {super.key, this.color = AppColors.amber});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        textScaler: TextScaler.noScaling,
        style: const TextStyle(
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
class GroupLabel extends StatelessWidget {
  const GroupLabel({super.key, required this.group});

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
