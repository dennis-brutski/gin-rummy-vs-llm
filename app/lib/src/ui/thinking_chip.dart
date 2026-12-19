import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A teal `Thinking 1.2s` chip with three dots: how long a seat has been
/// deciding.
class ThinkingChip extends StatelessWidget {
  const ThinkingChip(this.elapsed, {super.key});

  final Duration elapsed;

  @override
  Widget build(BuildContext context) {
    final seconds = (elapsed.inMilliseconds / 1000).toStringAsFixed(1);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.teal.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, alpha) in const [1.0, 0.6, 0.3].indexed) ...[
            if (i > 0) const SizedBox(width: 3),
            Container(
              key: ValueKey('thinking-dot-$i'),
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.teal.withValues(alpha: alpha),
              ),
            ),
          ],
          const SizedBox(width: 8),
          Text(
            'Thinking ${seconds}s',
            maxLines: 1,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: AppColors.teal,
            ),
          ),
        ],
      ),
    );
  }
}
