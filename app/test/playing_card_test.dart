import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/hand_parts.dart';
import 'package:gin_app/src/ui/playing_card.dart';
import 'package:gin_app/src/ui/suit_mark.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import 'support/phone_view.dart';

Widget _wrap(Widget child) => themedApp(Scaffold(body: Center(child: child)));

const _rank = ValueKey('playing-card-rank');
const _bigSuit = ValueKey('playing-card-big-suit');

/// The text of the face part [key] in the only card, and its colour.
(String, Color?) _part(WidgetTester tester, Key key) {
  final rich = tester.widget<RichText>(
    find.descendant(of: find.byKey(key), matching: find.byType(RichText)),
  );
  return (rich.text.toPlainText(), rich.text.style?.color);
}

Rect _rect(WidgetTester tester, Key key) => tester.getRect(
  find.descendant(of: find.byKey(key), matching: find.byType(RichText)),
);

/// The drawn suit of the only card: its suit, colour and painted rect.
(engine.Suit, Color, Rect) _bigSuitPart(WidgetTester tester) {
  final mark = tester.widget<SuitMark>(find.byKey(_bigSuit));
  final paint = find.descendant(
    of: find.byKey(_bigSuit),
    matching: find.byType(CustomPaint),
  );
  expect(paint, findsOneWidget);
  expect(
    find.descendant(of: find.byKey(_bigSuit), matching: find.byType(RichText)),
    findsNothing,
  );
  return (mark.suit, mark.color, tester.getRect(paint));
}

Future<void> _loadSpaceGrotesk(WidgetTester tester) async {
  await tester.runAsync(() async {
    final font = FontLoader('Space Grotesk')
      ..addFont(rootBundle.load('assets/fonts/SpaceGrotesk.ttf'));
    await font.load();
    await Future<void>.delayed(Duration.zero);
  });
  await tester.pump();
}

BoxDecoration _cardDecoration(WidgetTester tester) {
  final box = tester.widget<Container>(
    find
        .descendant(
          of: find.byType(PlayingCard),
          matching: find.byKey(const ValueKey('playing-card-body')),
        )
        .first,
  );
  return box.decoration! as BoxDecoration;
}

void main() {
  testWidgets('face-up card shows the rank and one drawn suit', (tester) async {
    await tester.pumpWidget(_wrap(PlayingCard(card: engine.Card.parse('Q♠'))));
    expect(find.bySemanticsLabel('Q♠'), findsOneWidget);
    expect(_part(tester, _rank), ('Q', AppColors.suitBlack));
    expect(find.byKey(const ValueKey('playing-card-suit')), findsNothing);
    expect(_bigSuitPart(tester).$1, engine.Suit.spades);
    expect(_bigSuitPart(tester).$2, AppColors.suitBlack);
    expect(find.textContaining('♠'), findsNothing);
    expect(_cardDecoration(tester).color, AppColors.cardFace);

    await tester.pumpWidget(_wrap(PlayingCard(card: engine.Card.parse('10♦'))));
    expect(find.bySemanticsLabel('10♦'), findsOneWidget);
    expect(_part(tester, _rank), ('10', AppColors.suitRed));
    expect(find.byKey(const ValueKey('playing-card-suit')), findsNothing);
    expect(_bigSuitPart(tester).$1, engine.Suit.diamonds);
    expect(_bigSuitPart(tester).$2, AppColors.suitRed);
    expect(find.textContaining('♦'), findsNothing);
  });

  testWidgets('every suit is drawn in its colour', (tester) async {
    for (final suit in engine.Suit.values) {
      final card = engine.Card.parse('A${suit.symbol}');
      await tester.pumpWidget(_wrap(PlayingCard(card: card)));
      final red = suit == engine.Suit.hearts || suit == engine.Suit.diamonds;
      final (drawn, color, _) = _bigSuitPart(tester);
      expect(drawn, suit);
      expect(color, red ? AppColors.suitRed : AppColors.suitBlack);
      expect(find.textContaining(suit.symbol), findsNothing);
    }
  });

  testWidgets('rank and drawn suit stay in the left strip of the card', (
    tester,
  ) async {
    await _loadSpaceGrotesk(tester);
    for (final name in ['10♦', 'Q♠', 'J♣', '8♥']) {
      for (final width in [72.0, 68.0, 52.0, 46.0]) {
        await tester.pumpWidget(
          _wrap(PlayingCard(card: engine.Card.parse(name), width: width)),
        );
        final card = tester.getRect(
          find.byKey(const ValueKey('playing-card-body')),
        );
        // The part a 52 px step leaves visible on a 68 px card, scaled.
        final strip = Rect.fromLTRB(
          card.left,
          card.top,
          card.left + card.width * 52 / 68,
          card.bottom,
        );
        final parts = {
          _rank: _rect(tester, _rank),
          _bigSuit: _bigSuitPart(tester).$3,
        };
        for (final MapEntry(key: key, value: part) in parts.entries) {
          final at = '$name at width $width, $key: $part in $strip';
          expect(part.left, greaterThanOrEqualTo(strip.left), reason: at);
          expect(part.top, greaterThanOrEqualTo(strip.top), reason: at);
          expect(part.right, lessThanOrEqualTo(strip.right), reason: at);
          expect(part.bottom, lessThanOrEqualTo(strip.bottom), reason: at);
        }
      }
    }
  });

  testWidgets('drawn suit sits right below the rank, 30 px on a 68 px card', (
    tester,
  ) async {
    await _loadSpaceGrotesk(tester);
    for (final name in ['10♦', 'Q♠']) {
      for (final width in [72.0, 68.0, 52.0, 46.0]) {
        await tester.pumpWidget(
          _wrap(PlayingCard(card: engine.Card.parse(name), width: width)),
        );
        final at = '$name at width $width';
        final unit = width / 68;
        // Offsets count from inside the 1.5 px outline.
        final card = tester
            .getRect(find.byKey(const ValueKey('playing-card-body')))
            .deflate(1.5);
        final rank = _rect(tester, _rank);
        final big = _bigSuitPart(tester).$3;
        expect(rank.bottom, lessThanOrEqualTo(big.top), reason: at);
        expect(big.left - card.left, closeTo(6 * unit, 0.01), reason: at);
        expect(big.top - card.top, closeTo(38 * unit, 0.01), reason: at);
        expect(big.width, closeTo(30 * unit, 0.01), reason: at);
        expect(big.height, closeTo(30 * unit, 0.01), reason: at);
        expect(rank.left - card.left, closeTo(6 * unit, 1), reason: at);
      }
    }
  });

  test('suit shapes fill the 24 px grid in the shape of their suit', () {
    // (inside, outside) points on the 24×24 grid.
    const points = {
      engine.Suit.spades: (Offset(12, 21), Offset(3, 3)),
      engine.Suit.hearts: (Offset(12, 12), Offset(12, 3)),
      engine.Suit.diamonds: (Offset(12, 12), Offset(5, 3)),
      engine.Suit.clubs: (Offset(12, 20), Offset(4, 21)),
    };
    for (final MapEntry(key: suit, value: (inside, outside))
        in points.entries) {
      final path = suitPath(suit);
      expect(path.contains(inside), isTrue, reason: '$suit $inside');
      expect(path.contains(outside), isFalse, reason: '$suit $outside');
      final bounds = path.getBounds();
      expect(bounds.left, greaterThanOrEqualTo(0), reason: '$suit');
      expect(bounds.top, greaterThanOrEqualTo(0), reason: '$suit');
      expect(bounds.right, lessThanOrEqualTo(24), reason: '$suit');
      expect(bounds.bottom, lessThanOrEqualTo(24), reason: '$suit');
    }
  });

  testWidgets('face-down card has the back colour and its label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(PlayingCard(card: engine.Card.parse('K♥'), faceUp: false)),
    );
    expect(find.bySemanticsLabel('Face-down card'), findsOneWidget);
    expect(find.bySemanticsLabel('K♥'), findsNothing);
    expect(find.text('K♥'), findsNothing);
    final back = _cardDecoration(tester);
    expect(back.color, AppColors.cardBack);
    expect((back.border! as Border).top.color, AppColors.cardFace);

    await tester.pumpWidget(_wrap(const PlayingCard(card: null)));
    expect(find.bySemanticsLabel('Face-down card'), findsOneWidget);
    expect(_cardDecoration(tester).color, AppColors.cardBack);
  });

  testWidgets('card keeps the 52x74 ratio', (tester) async {
    await tester.pumpWidget(
      _wrap(PlayingCard(card: engine.Card.parse('A♣'), width: 104)),
    );
    final size = tester.getSize(
      find.byKey(const ValueKey('playing-card-body')),
    );
    expect(size, const Size(104, 148));
  });

  testWidgets('a card is as high as cardHeight says, with cardLift above it', (
    tester,
  ) async {
    expect(cardHeight(52), 74);
    for (final width in [28.0, 52.0, 68.0]) {
      await tester.pumpWidget(
        _wrap(PlayingCard(card: engine.Card.parse('9♣'), width: width)),
      );
      final body = tester.getSize(
        find.byKey(const ValueKey('playing-card-body')),
      );
      expect(body.height, closeTo(cardHeight(width), 0.001));
      expect(
        tester.getSize(find.byType(PlayingCard)).height,
        closeTo(cardHeight(width) + cardLift, 0.001),
      );
    }
  });

  testWidgets('tap calls onTap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _wrap(PlayingCard(card: engine.Card.parse('7♣'), onTap: () => taps++)),
    );
    await tester.tap(find.bySemanticsLabel('7♣'));
    expect(taps, 1);
  });

  testWidgets('loose card has a dashed outline', (tester) async {
    final card = engine.Card.parse('9♣');
    const outline = ValueKey('playing-card-loose');
    await tester.pumpWidget(_wrap(PlayingCard(card: card)));
    expect(find.byKey(outline), findsNothing);

    await tester.pumpWidget(_wrap(PlayingCard(card: card, loose: true)));
    expect(find.byKey(outline), findsOneWidget);
  });

  testWidgets('selected loose card keeps its dashed outline', (tester) async {
    await tester.pumpWidget(
      _wrap(
        PlayingCard(card: engine.Card.parse('9♣'), loose: true, selected: true),
      ),
    );
    expect(find.byKey(const ValueKey('playing-card-loose')), findsOneWidget);
    expect(
      (_cardDecoration(tester).border! as Border).top.color,
      AppColors.amber,
    );
  });

  testWidgets('selected card is lifted', (tester) async {
    final card = engine.Card.parse('5♥');
    await tester.pumpWidget(_wrap(PlayingCard(card: card)));
    final restTop = tester
        .getTopLeft(find.byKey(const ValueKey('playing-card-body')))
        .dy;

    await tester.pumpWidget(_wrap(PlayingCard(card: card, selected: true)));
    await tester.pumpAndSettle();
    final liftedTop = tester
        .getTopLeft(find.byKey(const ValueKey('playing-card-body')))
        .dy;
    expect(restTop - liftedTop, 10);
    expect(
      (_cardDecoration(tester).border! as Border).top.color,
      AppColors.amber,
    );
  });

  test('cardRank is the rank without the suit, suitColor is red or black', () {
    expect(cardRank(engine.Card.parse('10♥')), '10');
    expect(cardRank(engine.Card.parse('Q♠')), 'Q');
    expect(cardRank(engine.Card.parse('A♦')), 'A');
    expect(suitColor(engine.Suit.hearts), AppColors.suitRed);
    expect(suitColor(engine.Suit.diamonds), AppColors.suitRed);
    expect(suitColor(engine.Suit.spades), AppColors.suitBlack);
    expect(suitColor(engine.Suit.clubs), AppColors.suitBlack);
  });
}
