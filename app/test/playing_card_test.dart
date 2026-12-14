import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/playing_card.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: buildTheme(),
  home: Scaffold(body: Center(child: child)),
);

const _rank = ValueKey('playing-card-rank');
const _suit = ValueKey('playing-card-suit');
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
  testWidgets('face-up card shows rank and suit in the suit colour', (
    tester,
  ) async {
    await tester.pumpWidget(_wrap(PlayingCard(card: engine.Card.parse('Q♠'))));
    expect(find.bySemanticsLabel('Q♠'), findsOneWidget);
    expect(_part(tester, _rank), ('Q', AppColors.suitBlack));
    expect(_part(tester, _suit), ('♠', AppColors.suitBlack));
    expect(_part(tester, _bigSuit), ('♠', AppColors.suitBlack));
    expect(_cardDecoration(tester).color, AppColors.cardFace);

    await tester.pumpWidget(_wrap(PlayingCard(card: engine.Card.parse('10♦'))));
    expect(find.bySemanticsLabel('10♦'), findsOneWidget);
    expect(_part(tester, _rank), ('10', AppColors.suitRed));
    expect(_part(tester, _suit), ('♦', AppColors.suitRed));
    expect(_part(tester, _bigSuit), ('♦', AppColors.suitRed));
  });

  testWidgets('rank and small suit stay in the left half of the card', (
    tester,
  ) async {
    await _loadSpaceGrotesk(tester);
    for (final name in ['10♦', 'Q♠']) {
      for (final width in [72.0, 52.0, 46.0]) {
        await tester.pumpWidget(
          _wrap(PlayingCard(card: engine.Card.parse(name), width: width)),
        );
        final card = tester.getRect(
          find.byKey(const ValueKey('playing-card-body')),
        );
        final half = Rect.fromLTRB(
          card.left,
          card.top,
          card.left + card.width / 2,
          card.bottom,
        );
        for (final key in [_rank, _suit]) {
          final part = _rect(tester, key);
          final at = '$name at width $width, $key: $part in $half';
          expect(part.left, greaterThanOrEqualTo(half.left), reason: at);
          expect(part.top, greaterThanOrEqualTo(half.top), reason: at);
          expect(part.right, lessThanOrEqualTo(half.right), reason: at);
          expect(part.bottom, lessThanOrEqualTo(half.bottom), reason: at);
        }
      }
    }
  });

  testWidgets('rank sits above the small suit, large suit inside the card', (
    tester,
  ) async {
    await _loadSpaceGrotesk(tester);
    for (final name in ['10♦', 'Q♠']) {
      for (final width in [72.0, 52.0, 46.0]) {
        await tester.pumpWidget(
          _wrap(PlayingCard(card: engine.Card.parse(name), width: width)),
        );
        final at = '$name at width $width';
        final card = tester.getRect(
          find.byKey(const ValueKey('playing-card-body')),
        );
        final rank = _rect(tester, _rank);
        final suit = _rect(tester, _suit);
        expect(rank.bottom, lessThanOrEqualTo(suit.top), reason: at);
        final big = _rect(tester, _bigSuit);
        expect(big.right, lessThanOrEqualTo(card.right), reason: at);
        expect(big.bottom, lessThanOrEqualTo(card.bottom), reason: at);
        // Bottom right: past the middle of the card both ways.
        expect(big.center.dx, greaterThan(card.center.dx), reason: at);
        expect(big.center.dy, greaterThan(card.center.dy), reason: at);
      }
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
}
