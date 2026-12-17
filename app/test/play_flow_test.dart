import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/fake_pacing.dart';
import 'support/positions.dart';

/// The app with in-memory fakes, the Greedy bot as [bot], the deal fixed by
/// [seed] and no waits between the bot's moves.
GinApp _app({Player? bot, int? seed, GameStore? games}) {
  final device = FakeDeviceServices();
  addTearDown(device.dispose);
  return GinApp(
    models: FakeModelStore(),
    games: games ?? MemoryGameStore(),
    device: device,
    bot: bot,
    seed: seed,
    pacing: const InstantPacing(),
  );
}

/// Taps the visible left edge of a card in the (overlapping) hand.
Future<void> _tapCard(WidgetTester tester, Card card) async {
  final f = find.bySemanticsLabel(card.toString());
  expect(f, findsOneWidget, reason: '$card is not shown');
  await tester.tapAt(tester.getTopLeft(f) + const Offset(4, 40));
  await tester.pump();
}

/// Selects [card], taps Knock and confirms the knock sheet's preselected
/// choice when it opens, then waits for the hand result.
Future<void> _knock(WidgetTester tester, Card card) async {
  await _tapCard(tester, card);
  await tester.tap(find.text('Knock'));
  await tester.pumpAndSettle();
  final confirm = find.textContaining(RegExp(r'^Knock with \d+$'));
  if (confirm.evaluate().isNotEmpty) {
    await tester.tap(confirm);
    await tester.pumpAndSettle();
  }
  expect(find.byType(HandResultScreen), findsOneWidget);
}

/// Starts a game against the Greedy bot and waits for the table.
Future<void> _openTable(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(bot: GreedyPlayer(), seed: 1));
  await tester.pumpAndSettle();
  await tester.tap(find.text('New game'));
  await tester.pumpAndSettle();
  await tester.tap(find.bySemanticsLabel('Greedy bot'));
  await tester.pumpAndSettle();
  expect(find.byType(TableScreen), findsOneWidget);
}

void main() {
  testWidgets('home, new game against a bot, knock, result, next hand', (
    tester,
  ) async {
    final Position(:seed, :actions) = knockChoicePosition;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(bot: GreedyPlayer(), seed: seed));
    await tester.pumpAndSettle();

    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Greedy bot'));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsOneWidget);
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    expect(c.state.seed, seed);

    // You make the fixture's moves by hand, the bot decides its own.
    for (final ReplayStep(:action, :seat) in replaySteps(seed, actions)!) {
      if (seat != 0) continue;
      switch (action) {
        case PassUpcard():
          await tester.tap(find.text('Pass'));
        case DrawStock():
          await tester.tap(find.bySemanticsLabel(RegExp(r'^Stock, \d+')));
        case Discard(:final card):
          await _tapCard(tester, card);
          await tester.tap(find.text('Discard $card'));
        default:
          fail('unexpected move $action');
      }
      await tester.pump();
    }
    expect([for (final h in c.state.history) h.action.id], actions);
    await _knock(tester, choiceKnock(c.state).discard);

    expect(
      find.textContaining(RegExp(r'^(Knock|Undercut!) \+\d+$')),
      findsOneWidget,
    );
    await tester.tap(find.text('Next hand'));
    await tester.pumpAndSettle();
    expect(find.byType(HandResultScreen), findsNothing);
    expect(find.byType(TableScreen), findsOneWidget);
    expect(c.state.handNo, 2);
    expect(find.bySemanticsLabel(RegExp(r'^Stock, \d+')), findsOneWidget);
  });

  testWidgets('system back on the hand result does not strand the game', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final games = MemoryGameStore();
    await games.save(
      SavedGame(
        seed: knockChoicePosition.seed,
        players: ['human', 'greedy'],
        actions: knockChoicePosition.actions,
      ),
    );
    await tester.pumpWidget(_app(bot: GreedyPlayer(), games: games));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    await _knock(tester, choiceKnock(c.state).discard);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HandResultScreen), findsOneWidget);

    await tester.tap(find.text('Next hand'));
    await tester.pumpAndSettle();
    expect(find.byType(HandResultScreen), findsNothing);
    expect(find.byType(TableScreen), findsOneWidget);
    expect(c.state.handNo, 2);
  });

  testWidgets('Menu, Back to home: Home offers to continue this game', (
    tester,
  ) async {
    await _openTable(tester);
    await tester.tap(find.text('Pass'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back to home'));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp(r'^Continue game, Hand 1 vs Greedy bot')),
      findsOneWidget,
    );
  });

  testWidgets('Menu, New game, confirmed: Home asks for the opponent', (
    tester,
  ) async {
    await _openTable(tester);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End game'));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsNothing);
    expect(find.text('Choose opponent'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Greedy bot'));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('GinApp builds with only its services', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.text('Gin Rummy\nvs Local AI'), findsWidgets);
    expect(find.text('New game'), findsOneWidget);
  });
}
