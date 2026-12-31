import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/action_text.dart';
import 'hand_parts.dart';
import 'phone_layout.dart';
import 'playing_card.dart';
import 'review_panel.dart';
import 'theme.dart';

/// The middle of the replay: the stock and the top discard, and beside them
/// the [move] and the model's [reason]. On a phone held sideways, these are
/// below the piles, and [footer] at the bottom. Text too long for the panel
/// scrolls inside it.
class ReplayPanel extends StatelessWidget {
  const ReplayPanel({
    super.key,
    required this.stock,
    required this.discard,
    required this.move,
    required this.reason,
    this.footer,
    this.costly,
    this.jumps,
  });

  final int stock;
  final engine.Card? discard;
  final String move;

  /// Null when nobody is asked for one.
  final String? reason;

  /// A line about the whole game, shown in landscape only.
  final String? footer;

  /// The costly move that comes next, told above [move].
  final engine.CostlyMove? costly;

  /// Buttons at the bottom, shown in landscape only.
  final Widget? jumps;

  static const _costlyStyle = TextStyle(
    fontSize: 13,
    height: 1.35,
    fontWeight: FontWeight.w600,
  );

  static const double _cardWidth = 52;
  static final double _cardHeight = cardHeight(_cardWidth);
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
    final landscape = isLandscapePhone(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: _padding),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.border),
      ),
      child: landscape
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: _piles(),
                ),
                const SizedBox(height: 8),
                Expanded(child: _text()),
                if (jumps case final jumps?) ...[
                  const SizedBox(height: 6),
                  jumps,
                ],
                if (footer case final footer?) ...[
                  const SizedBox(height: 6),
                  MediaQuery.withClampedTextScaling(
                    maxScaleFactor: _maxCaptionScale,
                    child: Text(
                      footer,
                      style: const TextStyle(
                        fontSize: _captionSize,
                        height: 1.3,
                        color: AppColors.muted,
                      ),
                    ),
                  ),
                ],
              ],
            )
          : Row(
              children: [
                _piles(),
                const SizedBox(width: 12),
                Expanded(child: _text()),
              ],
            ),
    );
  }

  Widget _piles() {
    final discard = this.discard;
    return MediaQuery.withClampedTextScaling(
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
    );
  }

  /// The costly move, the move and the reason; they scroll when they are too
  /// long.
  Widget _text() {
    final reason = this.reason;
    return SingleChildScrollView(
      // Every step starts at the top of its text.
      key: ValueKey((move, reason, stock, costly != null)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (costly case final costly?) ...[
            Text(
              '${describePlayed(costly.played)} · '
              '${wholePercent(costly.chancePlayed)} to win',
              style: _costlyStyle.copyWith(color: AppColors.amber),
            ),
            Text(
              'Better: ${describeBetter(costly.better)} · '
              '${wholePercent(costly.chanceBetter)} to win',
              style: _costlyStyle.copyWith(color: AppColors.meldLabel),
            ),
            const SizedBox(height: 2),
            const Text(
              "Judged from what you could see then, not from the bot's cards.",
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(height: 8),
          ],
          Text(
            move,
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
