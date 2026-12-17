import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'playing_card.dart';
import 'theme.dart';

/// The middle of the replay: the stock and the top discard, and beside them
/// the [move] and the model's [reason]. Text too long for the panel scrolls
/// inside it.
class ReplayPanel extends StatelessWidget {
  const ReplayPanel({
    super.key,
    required this.stock,
    required this.discard,
    required this.move,
    required this.reason,
    required this.moveMaxLines,
  });

  final int stock;
  final engine.Card? discard;
  final String move;

  /// Null when nobody is asked for one.
  final String? reason;

  /// Cuts [move] off after this many lines; null shows all of it.
  final int? moveMaxLines;

  static const double _cardWidth = 52;
  static const double _cardHeight = _cardWidth * 74 / 52;
  static const double _padding = 10;
  static const double _captionSize = 12;
  static const double _captionGap = 4;

  /// Larger captions would leave no room for the text beside the piles.
  static const double _maxCaptionScale = 1.5;

  /// The least height that shows the piles.
  static double minHeight(BuildContext context) {
    final caption = MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: _maxCaptionScale)
        .scale(_captionSize);
    return (2 * _padding + 2 + _cardHeight + _captionGap + caption * 1.4)
        .ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final discard = this.discard;
    final reason = this.reason;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: _padding),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: _maxCaptionScale,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Pile(
                  label: 'Stock, $stock cards',
                  caption: 'Stock · $stock',
                  child: const _PileCard(null),
                ),
                const SizedBox(width: 8),
                _Pile(
                  label: discard == null
                      ? 'Discard pile, empty'
                      : 'Discard pile, top $discard',
                  caption: 'Discard',
                  child: discard == null
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppColors.border),
                          ),
                        )
                      : _PileCard(discard),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SingleChildScrollView(
              // Every step starts at the top of its text.
              key: ValueKey((move, reason, stock)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    move,
                    maxLines: moveMaxLines,
                    overflow: moveMaxLines == null
                        ? null
                        : TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: AppColors.text,
                    ),
                  ),
                  if (reason != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      reason,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: AppColors.teal,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A pile over its [caption], read out as [label].
class _Pile extends StatelessWidget {
  const _Pile({
    required this.label,
    required this.caption,
    required this.child,
  });

  final String label;
  final String caption;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: ReplayPanel._cardWidth,
            height: ReplayPanel._cardHeight,
            child: child,
          ),
          const SizedBox(height: ReplayPanel._captionGap),
          // A wide caption gets smaller, to leave room for the text.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 84),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                caption,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: ReplayPanel._captionSize,
                  height: 1.3,
                  color: AppColors.muted,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A card without the space above that [PlayingCard] keeps for lifting it;
/// null is face down.
class _PileCard extends StatelessWidget {
  const _PileCard(this.card);

  final engine.Card? card;

  @override
  Widget build(BuildContext context) {
    return OverflowBox(
      alignment: Alignment.bottomCenter,
      maxHeight: double.infinity,
      child: PlayingCard(card: card, width: ReplayPanel._cardWidth),
    );
  }
}
