import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'seat_header.dart';
import 'theme.dart';

/// The left column of the play table in landscape: the status at the top,
/// below it the opponent's reason or the note, and at the bottom the
/// [deadwood] beside the [sort] button, or above it when the column is too
/// narrow. The button keeps its place at the right either way.
///
/// The texts are shortened to the height there is.
class TableSideColumn extends StatelessWidget {
  const TableSideColumn({
    super.key,
    required this.status,
    this.reason,
    this.note,
    required this.deadwood,
    required this.sort,
  });

  final String status;
  final String? reason;
  final String? note;
  final Widget deadwood;
  final Widget sort;

  @override
  Widget build(BuildContext context) {
    return CustomMultiChildLayout(
      delegate: _SideDelegate(),
      children: [
        LayoutId(
          id: _Part.story,
          child: _Story(status: status, reason: reason, note: note),
        ),
        LayoutId(id: _Part.deadwood, child: deadwood),
        LayoutId(id: _Part.sort, child: sort),
      ],
    );
  }
}

enum _Part { story, deadwood, sort }

class _SideDelegate extends MultiChildLayoutDelegate {
  static const double _gap = 8;

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints(maxWidth: size.width);
    final sort = layoutChild(
      _Part.sort,
      loose.copyWith(minHeight: 44, maxHeight: 44),
    );
    final deadwood = layoutChild(_Part.deadwood, loose);
    final sortTop = size.height - sort.height;
    final beside = deadwood.width + _gap + sort.width <= size.width;
    final deadwoodTop = beside
        ? sortTop + (sort.height - deadwood.height) / 2
        : sortTop - 2 - deadwood.height;
    positionChild(_Part.sort, Offset(size.width - sort.width, sortTop));
    positionChild(_Part.deadwood, Offset(0, deadwoodTop));
    layoutChild(
      _Part.story,
      BoxConstraints.tightFor(
        width: size.width,
        height: math.max(0, math.min(sortTop, deadwoodTop) - 4),
      ),
    );
    positionChild(_Part.story, Offset.zero);
  }

  @override
  bool shouldRelayout(_SideDelegate old) => false;
}

/// The status, and the reason or the note in the height it leaves.
class _Story extends StatelessWidget {
  const _Story({required this.status, this.reason, this.note});

  final String status;
  final String? reason;
  final String? note;

  /// The height of a line in font sizes: that of the theme (1.43), rounded up.
  static const double _line = 1.45;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final statusLine = scaler.scale(13) * _line;
    final reasonLine = scaler.scale(12) * _line;
    final more = (reason ?? '').isNotEmpty || note != null;
    return LayoutBuilder(
      builder: (context, constraints) {
        // One line of the reason is worth more than the status's last.
        final forStatus =
            constraints.maxHeight - (more ? SeatReason.gap + reasonLine : 0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              status,
              maxLines: (forStatus / statusLine).floor().clamp(1, 5),
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, color: AppColors.text),
            ),
            if (more)
              Expanded(
                child: LayoutBuilder(
                  builder: (context, left) {
                    final lines =
                        ((left.maxHeight - SeatReason.gap) / reasonLine)
                            .floor();
                    if (lines < 1) return const SizedBox();
                    return SeatReason(
                      reason: reason,
                      note: note,
                      maxLines: math.min(lines, 4),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
