import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_app/src/ui/models_screen.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';

Future<void> _pumpApp(
  WidgetTester tester, {
  required FakeModelStore models,
  required GameStore games,
  required FakeDeviceServices device,
  int? seed,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    GinApp(
      models: models,
      games: games,
      device: device,
      bot: GreedyPlayer(),
      seed: seed,
    ),
  );
  await tester.pumpAndSettle();
}

/// Leaves the table so no timers outlive the test.
Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  late FakeDeviceServices device;
  setUp(() => device = FakeDeviceServices());
  tearDown(() => device.dispose());

  testWidgets('continue only with a saved game', (tester) async {
    final games = MemoryGameStore();
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: games,
      device: device,
    );
    expect(find.bySemanticsLabel(RegExp('^Continue game')), findsNothing);

    final first = legalActions(newGame(7)).first.id;
    await games.save(
      SavedGame(seed: 7, players: ['human', 'bot'], actions: [first]),
    );
    await tester.pumpWidget(const SizedBox());
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: games,
      device: device,
    );
    expect(find.bySemanticsLabel(RegExp('^Continue game')), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    expect(c.state.seed, 7);
    expect(c.state.history.length, 1);
    expect(c.seats[1].kind, 'bot');
    await _teardown(tester);
  });

  testWidgets('new game against the Bot opens the table', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
      seed: 3,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Bot'));
    await tester.pumpAndSettle();

    expect(find.byType(TableScreen), findsOneWidget);
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    expect(c.state.seed, 3);
    expect(c.seats[1].kind, 'bot');
    expect(device.isAwake, isTrue);
    await _teardown(tester);
  });

  testWidgets('opponent picker shows each model with its badge', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(installed: {modelCatalog[1].id}),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();

    for (final m in modelCatalog) {
      final badge = m == modelCatalog[1] ? 'Installed' : 'Not downloaded';
      expect(find.bySemanticsLabel('${m.label}, $badge'), findsOneWidget);
    }
  });

  testWidgets('picking a missing model opens Models', (tester) async {
    final models = FakeModelStore();
    final m = modelCatalog[0];
    await _pumpApp(
      tester,
      models: models,
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('${m.label}, Not downloaded'));
    await tester.pumpAndSettle();

    expect(find.byType(ModelsScreen), findsOneWidget);
    expect(find.byType(TableScreen), findsNothing);
    expect(models.opened, isEmpty);
  });

  testWidgets('installed model plays as the LLM and logs its decisions', (
    tester,
  ) async {
    final models = FakeModelStore(installed: {modelCatalog[1].id});
    final m = modelCatalog[1];
    await _pumpApp(
      tester,
      models: models,
      games: MemoryGameStore(),
      device: device,
      seed: 5,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('${m.label}, Installed'));
    await tester.pumpAndSettle();

    expect(models.opened, [m.id]);
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    expect(c.seats[1].kind, 'llm');
    expect(c.seats[1].name, m.id);

    final log = File('${device.dir.path}/decisions.jsonl');
    for (var i = 0; i < 40 && !log.existsSync(); i++) {
      if (c.humanLegal.isNotEmpty) c.act(c.humanLegal.first);
      await tester.pump(const Duration(milliseconds: 700));
    }
    expect(log.existsSync(), isTrue);
    final line =
        jsonDecode(log.readAsLinesSync().first) as Map<String, Object?>;
    expect(line['type'], 'decision');
    expect(line['model'], m.id);
    expect(line['reason'], 'fake reason');
    expect(line['seed'], 5);
    await _teardown(tester);
  });

  testWidgets('Models opens from Home', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel(RegExp('^Models')));
    await tester.pumpAndSettle();
    expect(find.byType(ModelsScreen), findsOneWidget);
  });

  testWidgets('settings persist', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.bySemanticsLabel('Show reasoning live'));
    await tester.tap(find.bySemanticsLabel('Action only'));
    await tester.pumpAndSettle();

    final saved = Settings.load(File('${device.dir.path}/settings.json'));
    expect(saved.showReasoningLive, isTrue);
    expect(saved.mode, AnswerMode.jsonAction);

    await tester.pumpWidget(const SizedBox());
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
  });

  test('settings default to reasons hidden and json_reason', () {
    final s = Settings.load(File('${device.dir.path}/settings.json'));
    expect(s.showReasoningLive, isFalse);
    expect(s.mode, AnswerMode.jsonReason);
  });
}
