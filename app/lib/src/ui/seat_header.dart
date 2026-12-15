import 'package:material_ui/material_ui.dart';

import 'playing_card.dart';
import 'theme.dart';

/// A seat's name and score, its face-down cards (when given), a teal
/// `Thinking 1.2s` chip in their place while it decides and (when given) its
/// last reason, or else a muted [note] in its place.
class SeatHeader extends StatelessWidget {
  const SeatHeader({
    super.key,
    required this.name,
    required this.score,
    this.isAi = true,
    this.accent,
    this.thinking,
    this.reason,
    this.note,
    this.cards,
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

  /// Said, muted, where the reason would be while there is none.
  final String? note;

  /// How many face-down cards to show at the right; null shows none.
  final int? cards;

  @override
  Widget build(BuildContext context) {
    final accent = this.accent ?? (isAi ? AppColors.teal : AppColors.amber);
    final thinking = this.thinking;
    final reason = this.reason;
    final note = this.note;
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
              if (thinking != null)
                _ThinkingChip(thinking)
              else if (cards case final n? when n > 0)
                _FaceDownCards(count: n),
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
            )
          else if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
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

/// A seat's cards, face down, 28 wide and 10 apart.
class _FaceDownCards extends StatelessWidget {
  const _FaceDownCards({required this.count});

  final int count;

  static const double _w = 28;
  static const double _step = 10;

  @override
  Widget build(BuildContext context) {
    // PlayingCard leaves room above for lifting; the card shows below it.
    const height = _w * 74 / 52 + 10;
    return SizedBox(
      width: _w + _step * (count - 1),
      height: height - 10,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < count; i++)
            Positioned(
              left: i * _step,
              top: -10,
              child: const PlayingCard(card: null, faceUp: false, width: _w),
            ),
        ],
      ),
    );
  }
}
