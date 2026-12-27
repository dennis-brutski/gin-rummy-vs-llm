import 'package:material_ui/material_ui.dart';

import '../models/move_chances.dart';
import 'theme.dart';

/// How likely the Level 1 bot is to choose a move, such as `62%`: teal on the
/// surface, or filled teal for the move it would play. Lets taps through.
class MoveChanceChip extends StatelessWidget {
  const MoveChanceChip(this.chip, {super.key, this.boxKey});

  final MoveChance chip;

  /// The key of the chip's box, to find it.
  final Key? boxKey;

  static const double height = 18;

  @override
  Widget build(BuildContext context) {
    final best = chip.best;
    return IgnorePointer(
      child: Container(
        key: boxKey,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: best ? AppColors.teal : AppColors.surface,
          borderRadius: BorderRadius.circular(height / 2),
          border: Border.all(color: AppColors.teal, width: 1),
        ),
        child: Text(
          chip.text,
          maxLines: 1,
          softWrap: false,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 12,
            height: 1,
            fontWeight: FontWeight.w600,
            color: best ? AppColors.surface : AppColors.teal,
          ),
        ),
      ),
    );
  }
}
