import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

// What a hand in rows of groups is made of, on the play table and in the
// replay.

/// The space above a card that `PlayingCard` keeps for lifting it.
const double cardLift = 10;

/// The height of one row of a hand: the cards [cardWidth] wide with the space
/// to lift them, the group labels and the gap below.
double handRowHeight(BuildContext context, double cardWidth) {
  final label = 4 + MediaQuery.textScalerOf(context).scale(11) * 1.3;
  return cardWidth * 74 / 52 + cardLift + label + 6;
}

/// The amber ring around a new card [width] wide, and its `New` tag on the
/// upper edge, with [beside] right of the tag. Lies over the card and lets
/// taps through.
class NewCardMark extends StatelessWidget {
  const NewCardMark({super.key, required this.width, this.beside});

  final double width;

  /// Shown right of the tag, centred on it; nothing when null.
  final Widget? beside;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            key: const ValueKey('arranged-hand-new-ring'),
            width: width,
            height: width * 74 / 52,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(width * 0.15),
              border: Border.all(color: AppColors.amber, width: 3),
            ),
          ),
          if (beside case final beside?)
            Positioned(
              left: 0,
              width: width,
              top: -9,
              height: _NewTag.height,
              child: CustomMultiChildLayout(
                delegate: _BesideTag(),
                children: [
                  LayoutId(id: _BesideTag.tag, child: const _NewTag()),
                  LayoutId(id: _BesideTag.beside, child: beside),
                ],
              ),
            )
          else
            const Positioned(
              left: 0,
              right: 0,
              top: -9,
              child: Center(child: _NewTag()),
            ),
        ],
      ),
    );
  }
}

/// The tag centred, and the widget beside it on its right.
class _BesideTag extends MultiChildLayoutDelegate {
  static const tag = 'tag';
  static const beside = 'beside';

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints.loose(Size(double.infinity, size.height));
    final t = layoutChild(tag, loose);
    final b = layoutChild(beside, loose);
    positionChild(tag, Offset((size.width - t.width) / 2, 0));
    positionChild(
      beside,
      Offset((size.width + t.width) / 2 + 3, (size.height - b.height) / 2),
    );
  }

  @override
  bool shouldRelayout(_BesideTag oldDelegate) => false;
}

class _NewTag extends StatelessWidget {
  const _NewTag();

  /// 12 px text 1.3 high, 1 px above and below.
  static const double height = 12 * 1.3 + 2;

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
