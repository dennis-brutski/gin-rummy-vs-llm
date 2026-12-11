import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/playing_card.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: buildTheme(),
  home: Scaffold(body: Center(child: child)),
);

Color? _textColor(WidgetTester tester, String text) {
  final rich = tester.widget<RichText>(
    find
        .descendant(
          of: find.byType(PlayingCard),
          matching: find.byType(RichText),
        )
        .first,
  );
  expect(rich.text.toPlainText(), text);
  return rich.text.style?.color;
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
    expect(_textColor(tester, 'Q♠'), AppColors.suitBlack);
    expect(_cardDecoration(tester).color, AppColors.cardFace);

    await tester.pumpWidget(_wrap(PlayingCard(card: engine.Card.parse('10♦'))));
    expect(find.bySemanticsLabel('10♦'), findsOneWidget);
    expect(_textColor(tester, '10♦'), AppColors.suitRed);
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
