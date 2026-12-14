import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// The rank of [card] as printed on its face: `A`, `2`…`10`, `J`, `Q`, `K`.
String cardRank(engine.Card card) {
  final name = card.toString();
  return name.substring(0, name.length - card.suit.symbol.length);
}

/// The colour [suit] is printed in: red for diamonds and hearts, else black.
Color suitColor(engine.Suit suit) =>
    suit == engine.Suit.diamonds || suit == engine.Suit.hearts
    ? AppColors.suitRed
    : AppColors.suitBlack;

/// A suit drawn as a filled vector shape, [size] px square, so it looks the
/// same on every phone (no font, no emoji).
class SuitMark extends StatelessWidget {
  const SuitMark({
    super.key,
    required this.suit,
    required this.color,
    required this.size,
  });

  final engine.Suit suit;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _SuitPainter(suit: suit, color: color),
  );
}

class _SuitPainter extends CustomPainter {
  _SuitPainter({required this.suit, required this.color});

  final engine.Suit suit;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 24, size.height / 24)
      ..drawPath(suitPath(suit), Paint()..color = color)
      ..restore();
  }

  @override
  bool shouldRepaint(_SuitPainter old) =>
      old.suit != suit || old.color != color;
}

/// The outline of [suit] on a 24×24 grid, to be filled.
Path suitPath(engine.Suit suit) => switch (suit) {
  engine.Suit.spades => _spade(),
  engine.Suit.hearts => _heart(),
  engine.Suit.diamonds =>
    Path()
      ..moveTo(12, 1.5)
      ..lineTo(20, 12)
      ..lineTo(12, 22.5)
      ..lineTo(4, 12)
      ..close(),
  engine.Suit.clubs => _club(),
};

// M12 1.5C9 6 2.5 9.5 2.5 14c0 3 2.5 5 5.1 5 1.8 0 3.2-.8 3.7-1.8
// -.3 2.2-1.3 3.8-2.8 5.3h7c-1.5-1.5-2.5-3.1-2.8-5.3.5 1 1.9 1.8 3.7 1.8
// 2.6 0 5.1-2 5.1-5 0-4.5-6.5-8-9.5-12.5z
Path _spade() => Path()
  ..moveTo(12, 1.5)
  ..cubicTo(9, 6, 2.5, 9.5, 2.5, 14)
  ..relativeCubicTo(0, 3, 2.5, 5, 5.1, 5)
  ..relativeCubicTo(1.8, 0, 3.2, -.8, 3.7, -1.8)
  ..relativeCubicTo(-.3, 2.2, -1.3, 3.8, -2.8, 5.3)
  ..relativeLineTo(7, 0)
  ..relativeCubicTo(-1.5, -1.5, -2.5, -3.1, -2.8, -5.3)
  ..relativeCubicTo(.5, 1, 1.9, 1.8, 3.7, 1.8)
  ..relativeCubicTo(2.6, 0, 5.1, -2, 5.1, -5)
  ..relativeCubicTo(0, -4.5, -6.5, -8, -9.5, -12.5)
  ..close();

// M12 21.6C5 16.2 1.5 12.4 1.5 8.2 1.5 5 4 2.6 7 2.6c2.1 0 4 1.2 5 3
// 1-1.8 2.9-3 5-3 3 0 5.5 2.4 5.5 5.6 0 4.2-3.5 8-10.5 13.4z
Path _heart() => Path()
  ..moveTo(12, 21.6)
  ..cubicTo(5, 16.2, 1.5, 12.4, 1.5, 8.2)
  ..cubicTo(1.5, 5, 4, 2.6, 7, 2.6)
  ..relativeCubicTo(2.1, 0, 4, 1.2, 5, 3)
  ..relativeCubicTo(1, -1.8, 2.9, -3, 5, -3)
  ..relativeCubicTo(3, 0, 5.5, 2.4, 5.5, 5.6)
  ..relativeCubicTo(0, 4.2, -3.5, 8, -10.5, 13.4)
  ..close();

// Circles r 4.6 at (12, 6.8), (7, 13.6), (17, 13.6), and the stem
// M11 11.5h2c0 5 1 8.8 3 11H8c2-2.2 3-6 3-11z
Path _club() {
  final path = Path();
  for (final c in const [Offset(12, 6.8), Offset(7, 13.6), Offset(17, 13.6)]) {
    path.addOval(Rect.fromCircle(center: c, radius: 4.6));
  }
  return path
    ..moveTo(11, 11.5)
    ..relativeLineTo(2, 0)
    ..relativeCubicTo(0, 5, 1, 8.8, 3, 11)
    ..lineTo(8, 22.5)
    ..relativeCubicTo(2, -2.2, 3, -6, 3, -11)
    ..close();
}
