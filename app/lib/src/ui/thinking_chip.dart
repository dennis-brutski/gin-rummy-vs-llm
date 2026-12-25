import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A filled teal `Thinking 1.2s` chip: how long a seat has been deciding.
/// [compact] shows only `1.2s`, pale, for a line with little room.
class ThinkingChip extends StatelessWidget {
  const ThinkingChip(this.elapsed, {super.key, this.compact = false});

  final Duration elapsed;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final seconds = (elapsed.inMilliseconds / 1000).toStringAsFixed(1);
    return Container(
      padding: compact
          ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
          : const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: compact
            ? AppColors.teal.withValues(alpha: 0.12)
            : AppColors.teal,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact) ...[
            ThinkingDots(elapsed, color: AppColors.ground),
            const SizedBox(width: 8),
          ],
          Text(
            compact ? '${seconds}s' : 'Thinking ${seconds}s',
            semanticsLabel: 'Thinking ${seconds}s',
            maxLines: 1,
            style: TextStyle(
              fontSize: 13,
              fontWeight: compact ? FontWeight.w500 : FontWeight.w600,
              color: compact ? AppColors.teal : AppColors.ground,
              // Digits of equal width, so the chip stays still as they change.
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Three dots, the bright one moving on as [elapsed] grows.
class ThinkingDots extends StatelessWidget {
  const ThinkingDots(this.elapsed, {super.key, required this.color});

  final Duration elapsed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final bright = elapsed.inMilliseconds ~/ 300;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          Container(
            key: ValueKey('thinking-dot-$i'),
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(
                alpha: const [1.0, 0.6, 0.3][(bright - i) % 3],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
