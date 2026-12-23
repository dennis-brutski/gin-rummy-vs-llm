import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/ui/rules_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'support/phone_view.dart';

Future<void> _show(WidgetTester tester, {double textScale = 1}) async {
  setPhoneView(tester, size: const Size(360, 640));
  await pumpThemed(tester, const RulesScreen(), textScale: textScale);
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

  testWidgets('states both ways a hand is drawn', (tester) async {
    await _show(tester);
    for (final fact in [
      'Only 2 cards left in the stock and nobody knocked',
      '20 turns in a row in which nobody drew from the stock',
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
