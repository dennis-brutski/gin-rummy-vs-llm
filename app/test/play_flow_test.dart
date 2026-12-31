import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_app/src/ui/game_review_screen.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/replay_screen.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/fake_app_session.dart';
import 'support/fake_device_services.dart';
import 'support/fake_pacing.dart';
import 'support/fake_review_run.dart';
import 'support/phone_view.dart';
import 'support/positions.dart';

/// The app with in-memory fakes, the deal fixed by [seed] and no waits between
/// the bot's moves.
GinApp _app({int? seed, GameStore? games}) {
  final device = FakeDeviceServices();
  addTearDown(device.dispose);
  return GinApp(
    session: fakeSession(
      device: device,
      games: games,
      seed: seed,
      pacing: const InstantPacing(),
    ),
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

/// Starts a game against the Level 1 bot and waits for the table.
Future<void> _openTable(WidgetTester tester) async {
  setPhoneView(tester);
  await tester.pumpWidget(_app(seed: 1));
  await tester.pumpAndSettle();
  await tester.tap(find.text('New game'));
  await tester.pumpAndSettle();
  await tester.tap(find.bySemanticsLabel(RegExp('^Level 1 bot, ')));
  await tester.pumpAndSettle();
  expect(find.byType(TableScreen), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(NetAsset.net512.load);

  testWidgets('home, new game against a bot, knock, result, next hand', (
    tester,
  ) async {
    final Position(:seed, :actions) = level1KnockChoicePosition;
    setPhoneView(tester);
    await tester.pumpWidget(_app(seed: seed));
    await tester.pumpAndSettle();

    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^Level 1 bot, ')));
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
      await tester.pumpAndSettle();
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

  testWidgets('a hand is reviewed on its result, and Show opens the replay '
      'before the costly move', (tester) async {
    setPhoneView(tester);
    final games = MemoryGameStore();
    await games.save(
      SavedGame(
        seed: knockChoicePosition.seed,
        players: ['human', 'level1'],
        actions: knockChoicePosition.actions,
      ),
    );
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    final runs = <FakeReviewRun>[];
    await tester.pumpWidget(
      GinApp(
        session: fakeSession(
          device: device,
          games: games,
          pacing: const InstantPacing(),
          reviewer: fakeReviewer(runs: runs),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    await _knock(tester, choiceKnock(c.state).discard);
    expect(find.text('Checking your moves…'), findsOneWidget);

    const costly = (
      move: 2,
      played: DrawStock(),
      better: PassUpcard(),
      chancePlayed: 0.4,
      chanceBetter: 0.5,
    );
    final (:tasks, :answer) = runs.single.asked.single;
    answer.complete([
      for (final (i, _) in tasks.indexed)
        (costly: i == 0 ? costly : null, luck: 0),
    ]);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Show'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show'));
    await tester.pumpAndSettle();
    expect(find.byType(ReplayScreen), findsOneWidget);
    expect(
      find.text('Move 2 of ${knockChoicePosition.actions.length + 1}'),
      findsOneWidget,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next hand'));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('the replay that Show opens marks the costly move', (
    tester,
  ) async {
    setPhoneView(tester);
    final games = MemoryGameStore();
    await games.save(
      SavedGame(
        seed: knockChoicePosition.seed,
        players: ['human', 'level1'],
        actions: knockChoicePosition.actions,
      ),
    );
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    final runs = <FakeReviewRun>[];
    await tester.pumpWidget(
      GinApp(
        session: fakeSession(
          device: device,
          games: games,
          pacing: const InstantPacing(),
          reviewer: fakeReviewer(runs: runs),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    await _knock(tester, choiceKnock(c.state).discard);

    const costly = (
      move: 2,
      played: DrawStock(),
      better: PassUpcard(),
      chancePlayed: 0.4,
      chanceBetter: 0.5,
    );
    final (:tasks, :answer) = runs.single.asked.single;
    answer.complete([
      for (final (i, _) in tasks.indexed)
        (costly: i == 0 ? costly : null, luck: 0),
    ]);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Show'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show'));
    await tester.pumpAndSettle();

    Finder inReplay(Finder f) =>
        find.descendant(of: find.byType(ReplayScreen), matching: f);
    expect(
      inReplay(find.text('You drew from the stock · 40% to win')),
      findsOneWidget,
    );
    expect(inReplay(find.text('Better: pass · 50% to win')), findsOneWidget);
    expect(
      inReplay(find.bySemanticsLabel('Previous costly move')),
      findsOneWidget,
    );
    expect(inReplay(find.bySemanticsLabel('Next costly move')), findsOneWidget);
  });

  testWidgets('the review of the game opens from its last hand and from '
      'Results', (tester) async {
    setPhoneView(tester);
    final games = MemoryGameStore();
    final game = SavedGame(
      seed: greedyGame.seed,
      players: ['human', 'level1'],
      actions: greedyGame.actions,
    );
    await games.save(
      SavedGame(
        seed: game.seed,
        players: game.players,
        actions: greedyGame.back(1).actions,
      ),
    );
    await tester.pumpWidget(_app(games: games));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();
    await _tapCard(tester, Card.parse('7♦'));
    await tester.tap(find.text('Gin'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Review of the game'));
    await tester.pumpAndSettle();
    expect(find.byType(GameReviewScreen), findsOneWidget);
    expect(find.text('0 of 4 hands checked'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    final results = find.bySemanticsLabel(RegExp('^Results'));
    await tester.ensureVisible(results);
    await tester.tap(results);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel(RegExp('^Review of the game ')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<GameReviewScreen>(find.byType(GameReviewScreen))
          .game
          .toJson(),
      game.toJson(),
    );
  });

  testWidgets('system back on the hand result does not strand the game', (
    tester,
  ) async {
    setPhoneView(tester);
    final games = MemoryGameStore();
    await games.save(
      SavedGame(
        seed: knockChoicePosition.seed,
        players: ['human', 'level1'],
        actions: knockChoicePosition.actions,
      ),
    );
    await tester.pumpWidget(_app(games: games));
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
      find.bySemanticsLabel(RegExp(r'^Continue game, Hand 1 vs Level 1 bot')),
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
    await tester.tap(find.bySemanticsLabel(RegExp('^Level 1 bot, ')));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('GinApp builds with only its session', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.text('Gin Rummy\nvs Local AI'), findsWidgets);
    expect(find.text('New game'), findsOneWidget);
  });
}
