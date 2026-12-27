import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/ui/bots_screen.dart';
import 'package:material_ui/material_ui.dart';

import 'support/phone_view.dart';

Future<void> _show(WidgetTester tester, {double textScale = 1}) async {
  await loadAppFonts(tester);
  setPhoneView(tester, size: const Size(360, 640));
  await pumpThemed(tester, const BotsScreen(), textScale: textScale);
}

void main() {
  testWidgets('title, back button and the four sections', (tester) async {
    await _show(tester);
    expect(find.text('How the bots think'), findsOneWidget);
    expect(find.bySemanticsLabel('Back'), findsOneWidget);
    for (final heading in [
      'Network',
      'Monte Carlo search',
      'Deals',
      'Networks in this version',
    ]) {
      await tester.scrollUntilVisible(find.text(heading), 100);
      expect(find.text(heading), findsOneWidget);
    }
  });

  testWidgets('explains the network, the search and the deals', (tester) async {
    await _show(tester);
    for (final fact in [
      'It looks at everything the bot can see and rates each move.',
      'It learned by playing against itself, and later from its own searches.',
      'net1024 means that its two layers have 1,024 units each. Wider can '
          'hold more, but takes longer to calculate.',
      'r4 means the fourth round of training.',
      "The bot can't see your cards, so it imagines many hands you might hold.",
      'It plays each of its best moves out against them to the end of the '
          'hand, and takes the move that wins the game most often.',
      "How many hands it imagines: fewer when one move is clearly best, more "
          "when it's close.",
    ]) {
      final f = find.text(fact);
      await tester.scrollUntilVisible(f, 100);
      expect(f, findsOneWidget, reason: fact);
    }
  });

  testWidgets('names the network that each level uses', (tester) async {
    await _show(tester);
    expect(level2Bot.network, level1Bot.network);
    for (final line in [
      'Level 1 and 2: ${level1Bot.network}.',
      'Level 3: ${level3Bot.network}.',
    ]) {
      await tester.scrollUntilVisible(find.text(line), 100);
      expect(find.text(line), findsOneWidget);
    }
  });

  for (final textScale in [1.3, 2.0]) {
    testWidgets('scrolls without overflow at 360x640 and text scale '
        '$textScale', (tester) async {
      await _show(tester, textScale: textScale);
      await tester.scrollUntilVisible(find.textContaining('Level 3: '), 100);
      expect(tester.takeException(), isNull);
    });
  }
}
