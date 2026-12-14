import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';

/// The app with in-memory fakes, the Greedy bot as [bot] and the deal fixed by
/// [seed].
GinApp _app({Player? bot, int? seed}) {
  final device = FakeDeviceServices();
  addTearDown(device.dispose);
  return GinApp(
    models: FakeModelStore(),
    games: MemoryGameStore(),
    device: device,
    bot: bot,
    seed: seed,
  );
}

/// What the human does: pass the upcard, draw from the stock, knock as soon
/// as a knock is legal, otherwise discard Greedy's choice.
Future<Action?> _humanMove(GameState s, List<Action> legal) async {
  if (legal.contains(const PassUpcard())) return const PassUpcard();
  if (legal.contains(const DrawStock())) return const DrawStock();
  final knocks = legal.whereType<Knock>();
  if (knocks.isNotEmpty) return knocks.first;
  final d = await GreedyPlayer().decide(viewFor(s, 0), legal);
  return d.action is Discard ? d.action : null;
}

/// A seed where the human (seat 0), playing as [_humanMove] against Greedy,
/// can knock within 10 turns and the bot never ends the hand first.
Future<int> _knockSeed() async {
  final bot = GreedyPlayer();
  for (var seed = 1; seed < 1000; seed++) {
    var s = newGame(seed);
    var turns = 0;
    var ok = false;
    while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
      final legal = legalActions(s);
      final Action? a;
      if (s.turn == 0) {
        if (legal.any((a) => a is Gin || a is BigGin)) break;
        a = await _humanMove(s, legal);
        if (a == null) break;
        if (a is Discard || a is Knock) turns++;
        if (a is Knock) ok = true;
      } else {
        a = (await bot.decide(viewFor(s, 1), legal)).action;
      }
      s = apply(s, a);
      if (ok || turns >= 10) break;
    }
    if (ok && s.phase == Phase.handOver) return seed;
  }
  throw StateError('no seed where the human knocks');
}

/// Taps the visible left edge of a card in the (overlapping) hand.
Future<void> _tapCard(WidgetTester tester, Card card) async {
  final f = find.bySemanticsLabel(card.toString());
  expect(f, findsOneWidget, reason: '$card is not shown');
  await tester.tapAt(tester.getTopLeft(f) + const Offset(4, 40));
  await tester.pump();
}

/// Confirms the knock sheet's preselected choice when it is open.
Future<void> _confirmKnockSheet(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  final confirm = find.textContaining(RegExp(r'^Knock with \d+$'));
  if (confirm.evaluate().isEmpty) return;
  await tester.tap(confirm);
  await tester.pump();
}

/// Starts a game against the Greedy bot on [seed] and plays until the human
/// knocks and the hand result is shown. Returns the table's controller.
Future<GameController> _playToResult(WidgetTester tester, int seed) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(bot: GreedyPlayer(), seed: seed));
  await tester.pumpAndSettle();
  await tester.tap(find.text('New game'));
  await tester.pumpAndSettle();
  await tester.tap(find.bySemanticsLabel('Greedy bot'));
  await tester.pumpAndSettle();
  final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
  var knocked = false;
  for (var i = 0; i < 200 && !knocked; i++) {
    await tester.pump(const Duration(milliseconds: 700));
    final legal = c.humanLegal;
    if (legal.isEmpty) continue;
    final a = await _humanMove(c.state, legal);
    switch (a) {
      case PassUpcard():
        await tester.tap(find.text('Pass'));
      case DrawStock():
        await tester.tap(find.bySemanticsLabel(RegExp(r'^Stock, \d+')));
      case Knock(:final discard):
        await _tapCard(tester, discard);
        await tester.tap(find.text('Knock'));
        await _confirmKnockSheet(tester);
        knocked = true;
      case Discard(:final card):
        await _tapCard(tester, card);
        await tester.tap(find.text('Discard $card'));
      default:
        fail('unexpected move $a');
    }
    await tester.pump();
  }
  expect(knocked, isTrue);
  await tester.pumpAndSettle();
  expect(find.byType(HandResultScreen), findsOneWidget);
  return c;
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
    final seed = await _knockSeed();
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

    var knocked = false;
    for (var i = 0; i < 200 && !knocked; i++) {
      await tester.pump(const Duration(milliseconds: 700));
      final legal = c.humanLegal;
      if (legal.isEmpty) continue;
      final a = await _humanMove(c.state, legal);
      switch (a) {
        case PassUpcard():
          await tester.tap(find.text('Pass'));
        case DrawStock():
          await tester.tap(find.bySemanticsLabel(RegExp(r'^Stock, \d+')));
        case Knock(:final discard):
          await _tapCard(tester, discard);
          await tester.tap(find.text('Knock'));
          await _confirmKnockSheet(tester);
          knocked = true;
        case Discard(:final card):
          await _tapCard(tester, card);
          await tester.tap(find.text('Discard $card'));
        default:
          fail('unexpected move $a');
      }
      await tester.pump();
    }
    expect(knocked, isTrue);
    await tester.pumpAndSettle();

    expect(find.byType(HandResultScreen), findsOneWidget);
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

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('system back on the hand result does not strand the game', (
    tester,
  ) async {
    final seed = await _knockSeed();
    final c = await _playToResult(tester, seed);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HandResultScreen), findsOneWidget);

    await tester.tap(find.text('Next hand'));
    await tester.pumpAndSettle();
    expect(find.byType(HandResultScreen), findsNothing);
    expect(find.byType(TableScreen), findsOneWidget);
    expect(c.state.handNo, 2);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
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
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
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
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('GinApp builds with only its services', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.text('Gin Rummy\nvs Local AI'), findsWidgets);
    expect(find.text('New game'), findsOneWidget);
  });
}
