import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/rules_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _show(WidgetTester tester, {double textScale = 1}) async {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: const RulesScreen(),
    ),
  );
}

void main() {
  testWidgets('title, back button and the five sections', (tester) async {
    await _show(tester);
    expect(find.text('Rules'), findsOneWidget);
    expect(find.bySemanticsLabel('Back'), findsOneWidget);
    for (final heading in [
      'The deal',
      'Melds',
      'Your turn',
      'Ending a hand',
      'Winning',
    ]) {
      await tester.scrollUntilVisible(find.text(heading), 200);
      expect(find.text(heading), findsOneWidget);
    }
  });

  testWidgets('states the bonuses the engine scores', (tester) async {
    await _show(tester);
    for (final fact in [
      'Gin: no deadwood, 25 bonus',
      'Big gin: all 11 cards melded after the draw, 31 bonus',
      'scores the difference plus 25',
      'First to 100 wins: 100 bonus, plus 25 for each hand won',
    ]) {
      final f = find.textContaining(fact);
      await tester.scrollUntilVisible(f, 200);
      expect(f, findsOneWidget, reason: fact);
    }
  });

  testWidgets('scrolls without overflow at 360x640 and text scale 1.3', (
    tester,
  ) async {
    await _show(tester, textScale: 1.3);
    await tester.scrollUntilVisible(find.textContaining('First to 100'), 200);
    expect(tester.takeException(), isNull);
  });
}
