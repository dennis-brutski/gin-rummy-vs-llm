import 'package:material_ui/material_ui.dart';

import '../models/teacher_values.dart';
import 'theme.dart';

/// The Teacher's value of a move, such as `+4.2`: teal on the surface, or
/// filled teal for the move the Teacher would play. Lets taps through.
class TeacherChipView extends StatelessWidget {
  const TeacherChipView(this.chip, {super.key, this.boxKey});

  final TeacherChip chip;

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
