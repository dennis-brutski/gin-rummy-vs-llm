import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'seat_header.dart';
import 'theme.dart';

/// The left column of the play table in landscape: at the top the cards the
/// opponent has [taken] (when given), then the status, below it the opponent's
/// reason or the note, and at the bottom the [deadwood].
///
/// The texts are shortened to the height there is, and left out where the taken
/// cards need all of it; those scroll when even that is too little.
class TableSideColumn extends StatelessWidget {
  const TableSideColumn({
    super.key,
    this.taken,
    required this.status,
    this.reason,
    this.note,
    required this.deadwood,
  });

  final Widget? taken;
  final String status;
  final String? reason;
  final String? note;
  final Widget deadwood;

  @override
  Widget build(BuildContext context) {
    final story = _Story(status: status, reason: reason, note: note);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: switch (taken) {
            null => story,
            final taken => _below(taken, story),
          },
        ),
        const SizedBox(height: 4),
        deadwood,
      ],
    );
  }

  /// [story] in the height [taken] leaves.
  static Widget _below(Widget taken, _Story story) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: SingleChildScrollView(child: taken),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, left) =>
                left.maxHeight < _gap + _Story.statusLine(context)
                ? const SizedBox()
                : Padding(
                    padding: const EdgeInsets.only(top: _gap),
                    child: story,
                  ),
          ),
        ),
      ],
    ),
  );

  /// The gap below the taken cards.
  static const double _gap = 6;
}

/// The status, and the reason or the note in the height it leaves.
class _Story extends StatelessWidget {
  const _Story({required this.status, this.reason, this.note});

  final String status;
  final String? reason;
  final String? note;

  /// The height of a line in font sizes: that of the theme (1.43), rounded up.
  static const double _line = 1.45;

  /// The height of a line of the status.
  static double statusLine(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(13) * _line;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final statusLine = _Story.statusLine(context);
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
