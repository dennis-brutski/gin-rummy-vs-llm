import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A playing card, face up or face down, 52×74 at the default width.
///
/// [card] null or [faceUp] false draws the back. [selected] lifts the card
/// 10 px with an amber outline; [loose] gives a dashed amber outline
/// (deadwood).
class PlayingCard extends StatelessWidget {
  const PlayingCard({
    super.key,
    required this.card,
    this.faceUp = true,
    this.selected = false,
    this.loose = false,
    this.width = 52,
    this.onTap,
  });

  final engine.Card? card;
  final bool faceUp;
  final bool selected;
  final bool loose;
  final double width;
  final VoidCallback? onTap;

  static const double _lift = 10;

  bool get _showsFace => faceUp && card != null;

  @override
  Widget build(BuildContext context) {
    final height = width * 74 / 52;
    final radius = BorderRadius.circular(width * 0.15);
    final face = _showsFace;
    Widget body = Container(
      key: const ValueKey('playing-card-body'),
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: face ? AppColors.cardFace : AppColors.cardBack,
        borderRadius: radius,
        border: Border.all(
          color: selected
              ? AppColors.amber
              : face
              ? AppColors.border
              : AppColors.cardFace,
          width: selected ? 2 : 1.5,
        ),
      ),
      alignment: Alignment.center,
      child: face ? _Face(card: card!, width: width) : null,
    );
    if (loose) {
      body = CustomPaint(
        key: const ValueKey('playing-card-loose'),
        foregroundPainter: _DashedOutline(radius: width * 0.15),
        child: body,
      );
    }
    return Semantics(
      label: face ? card.toString() : 'Face-down card',
      button: onTap != null,
      selected: selected,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: width,
          height: height + _lift,
          child: Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 150),
                curve: Curves.easeOut,
                left: 0,
                top: selected ? 0 : _lift,
                child: body,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The face: rank at the top left with the suit right below it, and a large
/// suit at the bottom right, so the corner stays readable when the next card
/// covers the rest. All sizes follow the card's [width] (72 is the reference)
/// and ignore the system text size.
class _Face extends StatelessWidget {
  const _Face({required this.card, required this.width});

  final engine.Card card;
  final double width;

  @override
  Widget build(BuildContext context) {
    final red =
        card.suit == engine.Suit.diamonds || card.suit == engine.Suit.hearts;
    final color = red ? AppColors.suitRed : AppColors.suitBlack;
    final unit = width / 72;
    final inset = 7 * unit;
    final suit = card.suit.symbol;
    final name = card.toString();
    final rank = name.substring(0, name.length - suit.length);
    final rankSize = 25 * unit;

    Text text(Key key, String value, double size, {double spacing = 0}) => Text(
      value,
      key: key,
      maxLines: 1,
      softWrap: false,
      textScaler: TextScaler.noScaling,
      style: TextStyle(
        fontFamily: 'Space Grotesk',
        fontWeight: FontWeight.w700,
        fontSize: size,
        height: 1,
        letterSpacing: spacing,
        color: color,
      ),
    );

    return SizedBox.expand(
      child: Stack(
        children: [
          Positioned(
            left: inset,
            top: inset,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                text(
                  const ValueKey('playing-card-rank'),
                  rank,
                  rankSize,
                  spacing: -0.04 * rankSize,
                ),
                text(const ValueKey('playing-card-suit'), suit, 22 * unit),
              ],
            ),
          ),
          Positioned(
            right: inset,
            bottom: inset,
            child: text(
              const ValueKey('playing-card-big-suit'),
              suit,
              34 * unit,
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedOutline extends CustomPainter {
  _DashedOutline({required this.radius});

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.amber
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          Radius.circular(radius),
        ).deflate(1),
      );
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 7) {
        canvas.drawPath(metric.extractPath(d, d + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedOutline old) => old.radius != radius;
}
