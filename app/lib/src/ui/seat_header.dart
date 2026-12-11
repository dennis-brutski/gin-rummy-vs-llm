import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A seat's name and score, a teal `Thinking 1.2s` chip while it decides and
/// (when given) its last reason.
class SeatHeader extends StatelessWidget {
  const SeatHeader({
    super.key,
    required this.name,
    required this.score,
    this.isAi = true,
    this.accent,
    this.thinking,
    this.reason,
  });

  final String name;
  final int score;
  final bool isAi;

  /// The seat's colour for its icon and score, when seats are told apart by
  /// colour (the spectator screen); by default teal for the AI, amber for
  /// the human, with a plain score.
  final Color? accent;

  /// How long the seat has been deciding; null when it is not.
  final Duration? thinking;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final accent = this.accent ?? (isAi ? AppColors.teal : AppColors.amber);
    final thinking = this.thinking;
    final reason = this.reason;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: accent.withValues(alpha: 0.4)),
                ),
                child: Icon(
                  isAi ? Icons.smart_toy_outlined : Icons.person_outline,
                  size: 20,
                  color: accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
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
                    Text(
                      'Score $score',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: this.accent == null
                            ? null
                            : FontWeight.w600,
                        color: this.accent ?? AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (thinking != null) _ThinkingChip(thinking),
            ],
          ),
          if (reason != null && reason.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '“$reason”',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: AppColors.teal,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ThinkingChip extends StatelessWidget {
  const _ThinkingChip(this.elapsed);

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
