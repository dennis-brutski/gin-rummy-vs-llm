import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show SemanticsRole;

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/app_session.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/pacing.dart';
import 'package:gin_app/src/models/background_player.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_app/src/models/opponent.dart';
import 'package:gin_app/src/models/opponent_roster.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/home_screen.dart';
import 'package:gin_app/src/ui/models_screen.dart';
import 'package:gin_app/src/ui/results_screen.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_app_session.dart';
import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/fake_pacing.dart';
import 'support/memory_added_models_file.dart';
import 'support/memory_decision_log.dart';
import 'support/phone_view.dart';
import 'support/positions.dart';

/// The subtitle of the Level 2 bot's row in the settings.
const _fasterButOther =
    'Answers faster. The review uses Level 3 and may disagree';

Future<void> _pumpApp(
  WidgetTester tester, {
  required FakeModelStore models,
  required GameStore games,
  required FakeDeviceServices device,
  MemoryDecisionLog? log,
  int? seed,
  Pacing pacing = const InstantPacing(),
}) async {
  setPhoneView(tester);
  await tester.pumpWidget(
    GinApp(
      session: fakeSession(
        models: models,
        games: games,
        log: log,
        device: device,
        seed: seed,
        pacing: pacing,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// A [FakeModelStore] whose [open] waits until [gate] completes.
class _SlowModelStore extends FakeModelStore {
  _SlowModelStore({super.installed});

  final gate = Completer<void>();

  @override
  Future<LlmClient> open(
    ModelInfo m, {
    Set<String> alongside = const {},
  }) async {
    await gate.future;
    return super.open(m, alongside: alongside);
  }
}

/// Plays the human's first legal action until [log] has more than [count]
/// entries.
Future<void> _playUntilLogged(
  WidgetTester tester,
  MemoryDecisionLog log,
  int count,
) async {
  final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
  for (var i = 0; i < 40 && log.entries.length <= count; i++) {
    if (c.humanLegal.isNotEmpty) c.act(c.humanLegal.first);
    await tester.pump();
  }
  expect(log.entries.length, greaterThan(count));
}

/// Leaves the screen on top as the phone's back button does.
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Starts downloading [m] on the Models screen and comes back Home.
Future<void> _startDownload(WidgetTester tester, ModelInfo m) async {
  await tester.tap(find.bySemanticsLabel(RegExp('^Models')));
  await tester.pumpAndSettle();
  await tester.tap(find.bySemanticsLabel('Download ${m.label}'));
  await tester.pump();
  await _back(tester);
}

/// The tile of [o] where an opponent is picked: its name, a model's badge and
/// its description.
Finder _opponentTile(Opponent o) => find.bySemanticsLabel(
  RegExp(
    '^${RegExp.escape(o.label)}, (Installed, |Not downloaded, )?'
    '${RegExp.escape(o.description)}\$',
  ),
);

/// The tile of [m] with [badge] where an opponent is picked.
Finder _modelTile(ModelInfo m, String badge) =>
    find.bySemanticsLabel(RegExp('^${RegExp.escape(m.label)}, $badge, '));

/// Opens the closed Models section of the Choose opponent sheet.
Future<void> _openModels(WidgetTester tester) async {
  final header = find.bySemanticsLabel(RegExp(r'^Models, \d+$'));
  await tester.ensureVisible(header);
  await tester.pumpAndSettle();
  await tester.tap(header);
  await tester.pumpAndSettle();
}

/// Scrolls the sheet to [tile] and taps it.
Future<void> _tapTile(WidgetTester tester, Finder tile) async {
  await tester.ensureVisible(tile);
  await tester.pump();
  await tester.tap(tile);
}

Future<void> _playBot(WidgetTester tester) async {
  await tester.tap(find.text('New game'));
  await tester.pumpAndSettle();
  await tester.tap(_opponentTile(level1Bot));
  await tester.pumpAndSettle();
  expect(find.byType(TableScreen), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(NetAsset.net512.load);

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
      SavedGame(seed: 7, players: ['human', 'level1'], actions: [first]),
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
    expect(c.seats[1].participant.logType, 'bot');
  });

  for (final (bot, engine) in [
    (builtInBots[0], isA<NetPlayer>()),
    (builtInBots[1], isA<BackgroundPlayer>()),
    (builtInBots[2], isA<BackgroundPlayer>()),
  ]) {
    testWidgets('new game against the ${bot.label} opens the table', (
      tester,
    ) async {
      // Starts as on the phone, which readies the Level 1 bot.
      final started = await GinApp.onPhone(
        device,
        documents: device.dir,
        logs: () async => null,
      );
      addTearDown(started.session.dispose);
      await _pumpApp(
        tester,
        models: FakeModelStore(),
        games: MemoryGameStore(),
        device: device,
        seed: 3,
      );
      await tester.tap(find.text('New game'));
      await tester.pumpAndSettle();
      expect(find.text(bot.description), findsOneWidget);
      await tester.ensureVisible(_opponentTile(bot));
      await tester.pumpAndSettle();
      await tester.tap(_opponentTile(bot));
      await tester.pumpAndSettle();

      expect(find.byType(TableScreen), findsOneWidget);
      final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
      expect(c.state.seed, 3);
      expect(c.seats[1].participant.logType, 'bot');
      expect(c.seats[1].player, engine);
      expect(find.text(bot.label), findsOneWidget);
      expect(device.isAwake, isTrue);
    });
  }

  testWidgets('a new installation starts a new game with the Level 1 bot, its '
      'model not downloaded', (tester) async {
    final models = FakeModelStore();
    setPhoneView(tester);
    await tester.pumpWidget(
      GinApp(
        session: fakeSession(
          models: models,
          device: device,
          builtInModels: modelCatalog,
          seed: 3,
          pacing: const InstantPacing(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);
    expect(_modelTile(modelCatalog.single, 'Not downloaded'), findsOneWidget);
    await tester.ensureVisible(_opponentTile(level1Bot));
    await tester.pumpAndSettle();
    await tester.tap(_opponentTile(level1Bot));
    await tester.pumpAndSettle();

    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    expect(c.seats[1].participant.label, 'Level 1 bot');
    expect(models.downloads, isEmpty);
  });

  testWidgets('the games wait with the pacing of the app', (tester) async {
    final pacing = SteppedPacing();
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
      seed: 3,
      pacing: pacing,
    );
    await _playBot(tester);
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    // Plays you until the bot drew: it waits before it discards.
    for (var i = 0; i < 20 && pacing.waits.isEmpty; i++) {
      c.act(c.humanLegal.first);
      await tester.pump();
    }
    expect(c.state.turn, 1);
    expect(c.state.phase, Phase.discard);
    expect(pacing.waits, [const Duration(milliseconds: 600)]);
    pacing.next();
    await tester.pump();
    expect(c.humanLegal, isNotEmpty);
  });

  testWidgets('opponent picker shows each model with its badge', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(installed: {testModels[1].id}),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);

    for (final m in testModels) {
      final badge = m == testModels[1] ? 'Installed' : 'Not downloaded';
      expect(_modelTile(m, badge), findsOneWidget);
    }
    // The bots come first.
    final tops = [
      for (final tile in [
        _opponentTile(level1Bot),
        _opponentTile(botById('level2')!),
        _modelTile(testModels[0], 'Not downloaded'),
      ])
        tester.getTopLeft(tile).dy,
    ];
    expect(tops[0], lessThan(tops[1]));
    expect(tops[1], lessThan(tops[2]));
  });

  testWidgets('a model saved in added_models.json is offered after the '
      'built-in ones', (tester) async {
    const added = ModelInfo(
      id: 'hf://someone/Tiny-GGUF/Tiny.gguf',
      label: 'Tiny',
      uri: 'hf://someone/Tiny-GGUF/Tiny.gguf',
      approxMb: 100,
    );
    File('${device.dir.path}/added_models.json').writeAsStringSync(
      jsonEncode([added.toJson()]),
    );
    await _pumpApp(
      tester,
      models: FakeModelStore(installed: {added.id}),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);

    final tops = [
      for (final tile in [
        _modelTile(testModels.last, 'Not downloaded'),
        _modelTile(added, 'Installed'),
      ])
        tester.getTopLeft(tile).dy,
    ];
    expect(tops[0], lessThan(tops[1]));
  });

  testWidgets('picking a missing model opens Models', (tester) async {
    final models = FakeModelStore();
    final m = testModels[0];
    await _pumpApp(
      tester,
      models: models,
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);
    await _tapTile(tester, _modelTile(m, 'Not downloaded'));
    await tester.pumpAndSettle();

    expect(find.byType(ModelsScreen), findsOneWidget);
    expect(find.byType(TableScreen), findsNothing);
    expect(models.opened, isEmpty);
  });

  testWidgets('installed model plays as the LLM and logs its decisions', (
    tester,
  ) async {
    final log = MemoryDecisionLog();
    // Chatty 2B gives reasons; Terse 0.8B plays in score mode.
    final models = FakeModelStore(installed: {testModels[0].id});
    final m = testModels[0];
    await _pumpApp(
      tester,
      models: models,
      games: MemoryGameStore(),
      device: device,
      log: log,
      seed: 5,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);
    await _tapTile(tester, _modelTile(m, 'Installed'));
    await tester.pumpAndSettle();

    expect(models.opened, [m.id]);
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    expect(c.seats[1].participant.logType, 'local_llm');
    expect(c.seats[1].participant.logName, m.id);

    for (var i = 0; i < 40 && log.entries.isEmpty; i++) {
      if (c.humanLegal.isNotEmpty) c.act(c.humanLegal.first);
      await tester.pump();
    }
    expect(log.entries, isNotEmpty);
    final line = log.entries.first;
    expect(line['type'], 'decision');
    expect(line['model'], m.id);
    expect(line['reason'], 'fake reason');
    expect(line['seed'], 5);
  });

  for (final mode in [AnswerMode.jsonReason, AnswerMode.score]) {
    testWidgets('New game marks the models without reasons under the app '
        'mode ${mode.wire}', (tester) async {
      setPhoneView(tester);
      await tester.pumpWidget(
        GinApp(
          session: fakeSession(device: device, settings: Settings(mode: mode)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('New game'));
      await tester.pumpAndSettle();
      await _openModels(tester);
      // Terse 0.8B always plays in score mode; Chatty 2B has no fixed mode.
      expect(find.text('~530 MB · No reasons'), findsOneWidget);
      expect(
        find.text('~3100 MB · No reasons'),
        mode == AnswerMode.score ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('~3100 MB'),
        mode == AnswerMode.score ? findsNothing : findsOneWidget,
      );
      expect(find.text(level1Bot.description), findsOneWidget);
    });
  }

  testWidgets('the table says a model plays without reasons under the app '
      'mode', (tester) async {
    final m = testModels[1];
    setPhoneView(tester);
    await tester.pumpWidget(
      GinApp(
        session: fakeSession(
          models: FakeModelStore(installed: {m.id}),
          device: device,
          settings: Settings(showReasoningLive: true, mode: AnswerMode.score),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);
    await _tapTile(tester, _opponentTile(m));
    await tester.pumpAndSettle();

    expect(find.byType(TableScreen), findsOneWidget);
    expect(find.text('This model plays without reasons.'), findsOneWidget);
  });

  testWidgets('the table gets the settings', (tester) async {
    final settings = Settings();
    setPhoneView(tester);
    await tester.pumpWidget(
      GinApp(session: fakeSession(device: device, settings: settings)),
    );
    await tester.pumpAndSettle();
    await _playBot(tester);
    expect(
      tester.widget<TableScreen>(find.byType(TableScreen)).settings,
      same(settings),
    );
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

  testWidgets('the Models tile counts an added model saved on the phone', (
    tester,
  ) async {
    const added = ModelInfo(
      id: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
      label: 'Tiny Q4_K_M',
      uri: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
      approxMb: 120,
    );
    File(
      '${device.dir.path}/added_models.json',
    ).writeAsStringSync(jsonEncode([added.toJson()]));
    await _pumpApp(
      tester,
      models: FakeModelStore(installed: {testModels[1].id, added.id}),
      games: MemoryGameStore(),
      device: device,
    );
    expect(
      find.text(
        '2 on device · ${testModels[1].approxMb + added.approxMb} MB',
      ),
      findsOneWidget,
    );
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('Results and Models tiles are the same height at text scale '
        '$scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpApp(
        tester,
        models: FakeModelStore(installed: {testModels[0].id}),
        games: MemoryGameStore(),
        device: device,
      );
      final results = tester.getSize(find.bySemanticsLabel(RegExp('^Results')));
      final models = tester.getSize(find.bySemanticsLabel(RegExp('^Models')));
      expect(models.height, results.height);
    });
  }

  testWidgets('settings persist', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    const taken = 'Show cards the opponent took';
    final takenSwitch = find.descendant(
      of: find.bySemanticsLabel(taken),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(takenSwitch).value, isFalse);
    await tester.tap(find.bySemanticsLabel(taken));
    await tester.tap(find.bySemanticsLabel('Action only'));
    await tester.pumpAndSettle();

    final saved = Settings.load(File('${device.dir.path}/settings.json'));
    expect(saved.showTakenCards, isTrue);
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
    expect(tester.widget<Switch>(takenSwitch).value, isTrue);
  });

  testWidgets('Show reasons live is greyed out, even when it was saved on', (
    tester,
  ) async {
    final file = File('${device.dir.path}/settings.json')
      ..writeAsStringSync('{"show_reasoning_live":true}');
    final settings = Settings.load(file);
    expect(settings.showReasoningLive, isFalse);
    await tester.pumpWidget(
      GinApp(
        session: fakeSession(device: device, settings: settings),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    final row = find.bySemanticsLabel(RegExp('^Show reasons live, Not avail'));
    expect(
      tester.getSemantics(row),
      isSemantics(hasEnabledState: true, isEnabled: false, isToggled: false),
    );
    final reasons = tester.widget<Switch>(
      find.descendant(of: row, matching: find.byType(Switch)),
    );
    expect(reasons.value, isFalse);
    expect(reasons.onChanged, isNull);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(settings.showReasoningLive, isFalse);
  });

  testWidgets('the switch for the cards the opponent took is right below '
      'Show reasons live, off', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    const title = 'Show cards the opponent took';
    expect(
      find.text('What it picked up from the discard pile in this hand'),
      findsOneWidget,
    );
    final top = tester.getTopLeft(find.text(title)).dy;
    expect(
      top,
      greaterThan(tester.getTopLeft(find.text('Show reasons live')).dy),
    );
    expect(top, lessThan(tester.getTopLeft(find.text('Model answers')).dy));
    final takenSwitch = find.descendant(
      of: find.bySemanticsLabel(title),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(takenSwitch).value, isFalse);

    await tester.tap(find.bySemanticsLabel(title));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(takenSwitch).value, isTrue);
    final saved = Settings.load(File('${device.dir.path}/settings.json'));
    expect(saved.showTakenCards, isTrue);
    expect(saved.showReasoningLive, isFalse);
  });

  testWidgets('the settings sheet has a Coach section below the answer modes, '
      'the switch for the guess off', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Coach'), findsOneWidget);
    expect(find.text("Show opponent's guess"), findsOneWidget);
    expect(
      find.text('How likely the opponent thinks you hold each card'),
      findsOneWidget,
    );
    // Below the answer modes.
    expect(
      tester.getTopLeft(find.text('Coach')).dy,
      greaterThan(tester.getTopLeft(find.text('Action only')).dy),
    );
    final guessSwitch = find.descendant(
      of: find.bySemanticsLabel("Show opponent's guess"),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(guessSwitch).value, isFalse);

    await tester.tap(find.bySemanticsLabel("Show opponent's guess"));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(guessSwitch).value, isTrue);
    final saved = Settings.load(File('${device.dir.path}/settings.json'));
    expect(saved.showGuess, isTrue);
    expect(saved.showReasoningLive, isFalse);
  });

  testWidgets('the settings sheet has a Coach section with the review switch, '
      'on', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    const title = 'Review after each hand';
    expect(
      find.text('How much the cards and your moves changed your chance to win'),
      findsOneWidget,
    );
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(find.text('Debug'), findsNothing);
    expect(top(title), greaterThan(top('Coach')));
    expect(top(title), lessThan(top("Show opponent's guess")));
    final review = find.descendant(
      of: find.bySemanticsLabel(title),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(review).value, isTrue);

    await tester.tap(find.bySemanticsLabel(title));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(review).value, isFalse);
    final saved = Settings.load(File('${device.dir.path}/settings.json'));
    expect(saved.reviewHands, isFalse);
  });

  testWidgets('the Level 2 row says that the review may disagree', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    expect(find.text(_fasterButOther), findsOneWidget);
  });

  testWidgets("the Coach section has the switch for a bot's moves, off", (
    tester,
  ) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    const title = "Show a bot's moves";
    expect(find.text(title), findsOneWidget);
    expect(
      find.text(
        'The best move is marked. After some seconds of thinking, the best '
        'moves show your chance to win the game',
      ),
      findsOneWidget,
    );
    // Below the guess's switch.
    expect(
      tester.getTopLeft(find.text(title)).dy,
      greaterThan(tester.getTopLeft(find.text("Show opponent's guess")).dy),
    );
    final movesSwitch = find.descendant(
      of: find.bySemanticsLabel(title),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(movesSwitch).value, isFalse);

    await tester.tap(find.bySemanticsLabel(title));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(movesSwitch).value, isTrue);
    final saved = Settings.load(File('${device.dir.path}/settings.json'));
    expect(saved.showNeuralMoves, isTrue);
    expect(saved.showGuess, isFalse);
  });

  group("the rows of the bot that thinks about the player's moves", () {
    late final level3 = find.bySemanticsLabel('Level 3 bot, Thinks longer');
    late final thinking = find.bySemanticsLabel(
      'Level 2 bot, $_fasterButOther',
    );
    late final toggle = find.bySemanticsLabel("Show a bot's moves");

    Settings saved() => Settings.load(File('${device.dir.path}/settings.json'));

    Future<void> openSettings(
      WidgetTester tester, {
      Size size = const Size(360, 780),
      EdgeInsets insets = EdgeInsets.zero,
      double textScale = 1,
      Settings? settings,
    }) async {
      await loadAppFonts(tester);
      setPhoneView(tester, size: size, insets: insets);
      final catalog = ModelCatalog(file: MemoryAddedModelsFile());
      final downloads = ModelDownloads(
        store: FakeModelStore(),
        catalog: catalog,
        device: device,
      );
      addTearDown(downloads.dispose);
      await pumpThemed(
        tester,
        HomeScreen(
          roster: OpponentRoster(
            downloads: downloads,
            catalog: catalog,
            mode: () => AnswerMode.jsonReason,
          ),
          settings: settings ?? saved(),
          onPlay: (_) {},
          onModels: () {},
          onResults: () {},
          onWatch: () {},
        ),
        textScale: textScale,
      );
      await tester.tap(find.bySemanticsLabel('Settings'));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    void expectRow(
      WidgetTester tester,
      Finder row, {
      required bool picked,
      required bool enabled,
    }) => expect(
      tester.getSemantics(row),
      isSemantics(
        hasCheckedState: true,
        isChecked: picked,
        isInMutuallyExclusiveGroup: true,
        hasEnabledState: true,
        isEnabled: enabled,
        hasTapAction: enabled,
      ),
    );

    /// The colours of the ring and, when it is there, the dot in [row].
    List<Color> dotColours(WidgetTester tester, Finder row) => [
      for (final box in tester.widgetList<DecoratedBox>(
        find.descendant(of: row, matching: find.byType(DecoratedBox)),
      ))
        if (box.decoration case BoxDecoration(
          shape: BoxShape.circle,
          :final color,
          :final border,
        ))
          color ?? (border! as Border).top.color,
    ];

    testWidgets('are shown and disabled while the switch is off', (
      tester,
    ) async {
      await openSettings(tester);
      expectRow(tester, level3, picked: false, enabled: false);
      expectRow(tester, thinking, picked: true, enabled: false);
      expect(
        tester.getTopLeft(level3).dy,
        lessThan(tester.getTopLeft(thinking).dy),
      );
      final opacity = find.ancestor(
        of: find.text('Level 3 bot'),
        matching: find.byWidgetPredicate(
          (w) => w is Opacity && w.opacity == 0.4,
        ),
      );
      expect(opacity, findsOneWidget);

      await tap(tester, level3);
      expectRow(tester, level3, picked: false, enabled: false);
      expectRow(tester, thinking, picked: true, enabled: false);
      expect(saved().level3Moves, isFalse);

      await tap(tester, toggle);
      expect(opacity, findsNothing);
    });

    testWidgets('pick the bot while the switch is on, also for later', (
      tester,
    ) async {
      await openSettings(tester);
      await tap(tester, toggle);
      expectRow(tester, level3, picked: false, enabled: true);
      expectRow(tester, thinking, picked: true, enabled: true);

      await tap(tester, level3);
      expectRow(tester, level3, picked: true, enabled: true);
      expectRow(tester, thinking, picked: false, enabled: true);
      expect(saved().level3Moves, isTrue);
      expect(saved().showNeuralMoves, isTrue);

      await tap(tester, toggle);
      expectRow(tester, level3, picked: true, enabled: false);
      expect(saved().level3Moves, isTrue);
      expect(saved().showNeuralMoves, isFalse);

      await tap(tester, toggle);
      expectRow(tester, level3, picked: true, enabled: true);

      await tap(tester, thinking);
      expectRow(tester, thinking, picked: true, enabled: true);
      expect(saved().level3Moves, isFalse);
    });

    testWidgets('have an amber dot when picked and a muted ring when not', (
      tester,
    ) async {
      await openSettings(tester, settings: Settings(showNeuralMoves: true));
      expect(dotColours(tester, thinking), [AppColors.amber, AppColors.amber]);
      expect(dotColours(tester, level3), [AppColors.muted]);
    });

    testWidgets('are as wide as the switch above and can be tapped at the '
        'edge', (tester) async {
      await openSettings(tester, settings: Settings(showNeuralMoves: true));
      await tester.ensureVisible(thinking);
      await tester.pumpAndSettle();
      final row = tester.getRect(level3);
      final above = tester.getRect(toggle);
      expect(row.left, above.left);
      expect(row.right, above.right);
      expect(row.height, greaterThanOrEqualTo(52));
      // The indent, the ring and the gap.
      expect(tester.getTopLeft(find.text('Level 3 bot')).dx, row.left + 44);

      await tester.tapAt(row.centerRight - const Offset(2, 0));
      await tester.pumpAndSettle();
      expectRow(tester, level3, picked: true, enabled: true);
    });

    testWidgets('are read as one group of radio buttons', (tester) async {
      await openSettings(tester);
      final group = tester.getSemantics(level3).parent!;
      expect(group.role, SemanticsRole.radioGroup);
      expect(tester.getSemantics(thinking).parent, group);
      expect(group.childrenCount, 2);
    });

    for (final (:size, :insets, :textScale) in [
      for (final textScale in [1.0, 1.3, 2.0])
        (
          size: const Size(360, 640),
          insets: EdgeInsets.zero,
          textScale: textScale,
        ),
      ...landscapeCases,
      (size: const Size(640, 360), insets: EdgeInsets.zero, textScale: 2.0),
    ]) {
      testWidgets('keep the height of the sheet and fit on '
          '${size.width.round()}x${size.height.round()} at text scale '
          '$textScale', (tester) async {
        await openSettings(
          tester,
          size: size,
          insets: insets,
          textScale: textScale,
        );
        double height() => tester
            .getSize(
              find.ancestor(of: toggle, matching: find.byType(Column)).first,
            )
            .height;
        final off = height();
        for (final row in [level3, thinking]) {
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          expectOnScreen(tester, row, tappable: true);
        }
        await tap(tester, toggle);
        expect(saved().showNeuralMoves, isTrue);
        expect(height(), off);
        expect(tester.takeException(), isNull);
      });
    }
  });

  for (final (:size, :insets, :textScale) in [
    (size: const Size(360, 640), insets: EdgeInsets.zero, textScale: 1.0),
    (size: const Size(360, 640), insets: EdgeInsets.zero, textScale: 2.0),
    ...landscapeCases,
  ]) {
    testWidgets('the settings sheet ends with Licences, which opens the '
        'licence page, on ${size.width.round()}x${size.height.round()} at '
        'text scale $textScale', (tester) async {
      await loadAppFonts(tester);
      setPhoneView(tester, size: size, insets: insets);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpApp(
        tester,
        models: FakeModelStore(),
        games: MemoryGameStore(),
        device: device,
      );
      await tester.tap(find.bySemanticsLabel('Settings'));
      await tester.pumpAndSettle();
      final licences = find.bySemanticsLabel('Licences');
      await tester.ensureVisible(licences);
      await tester.pumpAndSettle();
      expectOnScreen(tester, licences, tappable: true);
      expect(
        tester.getSemantics(licences),
        isSemantics(isButton: true, hasTapAction: true),
      );
      expect(
        tester.getTopLeft(licences).dy,
        greaterThanOrEqualTo(
          tester
              .getBottomLeft(
                find.bySemanticsLabel('Level 2 bot, $_fasterButOther'),
              )
              .dy,
        ),
      );

      await tester.tap(licences);
      await tester.pumpAndSettle();
      expect(
        tester.widget<LicensePage>(find.byType(LicensePage)).applicationName,
        'Gin Rummy vs Local AI',
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('screen stays awake while a download outlives a game', (
    tester,
  ) async {
    final models = FakeModelStore();
    final m = testModels[0];
    await _pumpApp(
      tester,
      models: models,
      games: MemoryGameStore(),
      device: device,
      seed: 3,
    );
    await _startDownload(tester, m);
    expect(device.isAwake, isTrue);

    await _playBot(tester);
    await _back(tester);
    expect(find.byType(TableScreen), findsNothing);
    expect(device.isAwake, isTrue);

    await models.finish(m);
    await tester.pumpAndSettle();
    expect(device.isAwake, isFalse);
  });

  testWidgets('screen stays awake when a download ends during a game', (
    tester,
  ) async {
    final models = FakeModelStore();
    final m = testModels[0];
    await _pumpApp(
      tester,
      models: models,
      games: MemoryGameStore(),
      device: device,
      seed: 3,
    );
    await _startDownload(tester, m);
    await _playBot(tester);

    await models.finish(m);
    await tester.pump();
    expect(device.isAwake, isTrue);

    await _back(tester);
    expect(device.isAwake, isFalse);
  });

  testWidgets('a continued game keeps its game id in the decision log', (
    tester,
  ) async {
    final log = MemoryDecisionLog();
    final m = testModels[1];
    final games = MemoryGameStore();
    await _pumpApp(
      tester,
      models: FakeModelStore(installed: {m.id}),
      games: games,
      device: device,
      log: log,
      seed: 5,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);
    await _tapTile(tester, _modelTile(m, 'Installed'));
    await tester.pumpAndSettle();
    await _playUntilLogged(tester, log, 0);
    final before = log.entries.length;

    await _back(tester);
    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();
    await _playUntilLogged(tester, log, before);

    final ids = {for (final l in log.entries) l['game_id']};
    expect(ids, hasLength(1));
  });

  testWidgets("a continued hand's result lists the reasons from before it was "
      'left', (tester) async {
    // Chatty 2B gives reasons; Terse 0.8B plays in score mode.
    final m = testModels[0];
    // Neither side takes a discard or knocks, so the hand is long.
    final client = ScriptedAppLlmClient(m.id, (r, n) {
      final action = r.choices.firstWhere(
        (c) => c == 'pass' || c == 'draw stock' || c.startsWith('discard '),
      );
      return jsonEncode({'reason': 'why $n', 'action': action});
    });
    await _pumpApp(
      tester,
      models: ScriptedModelStore(installed: {m.id}, clients: {m.id: client}),
      games: MemoryGameStore(),
      device: device,
      seed: 5,
    );
    // Plays until [done], the human with the first such action.
    Future<void> play(bool Function(GameState s) done) async {
      final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
      for (var i = 0; i < 200 && !done(c.state); i++) {
        for (final a in c.humanLegal) {
          if (a is PassUpcard || a is DrawStock || a is Discard) {
            c.act(a);
            break;
          }
        }
        await tester.pump();
      }
      expect(done(c.state), isTrue);
    }

    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);
    await _tapTile(tester, _modelTile(m, 'Installed'));
    await tester.pumpAndSettle();
    await play((s) => client.requests >= 5);
    await _back(tester);
    final before = client.requests;

    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    expect(c.state.history, isNotEmpty);
    expect(c.state.phase, isNot(Phase.handOver));
    await play((s) => s.phase == Phase.handOver);
    await tester.pumpAndSettle();
    expect(client.requests, greaterThan(before));

    // The move number and the reason of each listed move, from top to bottom.
    final texts = tester.widgetList<Text>(
      find.descendant(
        of: find.byType(HandResultScreen),
        matching: find.byType(Text),
      ),
    );
    expect(
      [
        for (final t in texts)
          if (t.data case final text? when text.startsWith('Move ')) text,
      ],
      [
        for (final (i, h) in c.state.history.indexed)
          if (h.seat == 1) 'Move ${i + 1}',
      ],
    );
    expect(
      [
        for (final t in texts)
          ?RegExp('“(.*)”').firstMatch(t.textSpan?.toPlainText() ?? '')?[1],
      ],
      [for (var n = 0; n < client.requests; n++) 'why $n'],
    );
  });

  testWidgets('continue against an installed model loads it and replays', (
    tester,
  ) async {
    final m = testModels[1];
    final models = FakeModelStore(installed: {m.id});
    final games = MemoryGameStore();
    final first = legalActions(newGame(7)).first.id;
    await games.save(
      SavedGame(seed: 7, players: ['human', m.id], actions: [first]),
    );
    await _pumpApp(tester, models: models, games: games, device: device);
    expect(find.textContaining('vs ${m.label}'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();

    expect(models.opened, [m.id]);
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    expect(c.state.seed, 7);
    expect(c.state.history.length, 1);
    expect(c.seats[1].participant.logType, 'local_llm');
    expect(c.seats[1].participant.logName, m.id);
  });

  testWidgets('continue against a model no longer installed opens Models', (
    tester,
  ) async {
    final m = testModels[1];
    final models = FakeModelStore();
    final games = MemoryGameStore();
    final first = legalActions(newGame(7)).first.id;
    await games.save(
      SavedGame(seed: 7, players: ['human', m.id], actions: [first]),
    );
    await _pumpApp(tester, models: models, games: games, device: device);

    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();

    expect(find.byType(ModelsScreen), findsOneWidget);
    expect(find.byType(TableScreen), findsNothing);
    expect(models.opened, isEmpty);
  });

  testWidgets('a second Continue tap while loading is ignored', (tester) async {
    final m = testModels[1];
    final models = _SlowModelStore(installed: {m.id});
    final games = MemoryGameStore();
    final first = legalActions(newGame(7)).first.id;
    await games.save(
      SavedGame(seed: 7, players: ['human', m.id], actions: [first]),
    );
    await _pumpApp(tester, models: models, games: games, device: device);

    final cont = find.bySemanticsLabel(RegExp('^Continue game'));
    await tester.tap(cont);
    await tester.pump();
    await tester.tap(cont);
    await tester.pump();
    models.gate.complete();
    await tester.pumpAndSettle();

    expect(models.opened, [m.id]);
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('New game while a model loads is ignored', (tester) async {
    final m = testModels[1];
    final models = _SlowModelStore(installed: {m.id});
    await _pumpApp(
      tester,
      models: models,
      games: MemoryGameStore(),
      device: device,
    );

    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('New game'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final pick = _modelTile(m, 'Installed');
      final section = find.bySemanticsLabel(RegExp(r'^Models, \d+$'));
      if (section.evaluate().isNotEmpty) {
        await tester.ensureVisible(section);
        await tester.pump();
        await tester.tap(section);
        await tester.pump();
      }
      if (pick.evaluate().isNotEmpty) {
        await _tapTile(tester, pick);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }
    }
    expect(find.text('Loading ${m.label}…'), findsOneWidget);
    models.gate.complete();
    await tester.pumpAndSettle();

    expect(models.opened, [m.id]);
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('the end of a game is logged with its players and winner', (
    tester,
  ) async {
    final log = MemoryDecisionLog();
    final m = testModels[0];
    // Saved one move before the end, with the human to make it.
    final Position(:seed, actions: ids) = greedyGame;
    final end = greedyGame.state;
    final human = replaySteps(seed, ids)!.last.seat!;
    final games = MemoryGameStore();
    await games.save(
      SavedGame(
        seed: seed,
        players: human == 0 ? ['human', m.id] : [m.id, 'human'],
        actions: ids.sublist(0, ids.length - 1),
      ),
    );
    await _pumpApp(
      tester,
      models: FakeModelStore(installed: {m.id}),
      games: games,
      device: device,
      log: log,
    );
    await tester.tap(find.bySemanticsLabel(RegExp('^Continue game')));
    await tester.pumpAndSettle();
    final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
    c.act(c.humanLegal.firstWhere((a) => a.id == ids.last));
    await tester.pump();

    final line = log.ofType('game').single;
    expect(line['game_id'], '$seed');
    expect(line['players'], human == 0 ? ['You', m.id] : [m.id, 'You']);
    expect(
      line['player_types'],
      human == 0 ? ['human', 'local_llm'] : ['local_llm', 'human'],
    );
    expect(line['winner'], end.lastHand!.winner);
    expect(line['final_scores'], end.finalScores);
  });

  testWidgets('the app on the phone keeps its files in the documents folder', (
    tester,
  ) async {
    final log = File('${device.dir.path}/decisions.jsonl')
      ..writeAsStringSync('{"type":"game"}\n');
    File(
      '${device.dir.path}/settings.json',
    ).writeAsStringSync('{"show_taken_cards":true}');
    await tester.pumpWidget(
      await GinApp.onPhone(
        device,
        documents: device.dir,
        logs: () async => null,
      ),
    );
    await tester.pump();

    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch).at(1)).value, isTrue);
    await _back(tester);

    await tester.tap(find.bySemanticsLabel(RegExp('^Results')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('Export log'));
    await tester.pump();
    expect([for (final f in device.shares.single) f.path], [log.path]);
  });

  test('the app on the phone can create the Level 1 bot', () async {
    final app = await GinApp.onPhone(
      device,
      documents: device.dir,
      logs: () async => null,
    );
    addTearDown(app.session.dispose);
    expect(botById('level1')!.newPlayer(), isA<NetPlayer>());
  });

  group('the game files on the phone', () {
    Future<AppSession> session(Future<Directory?> Function() logs) async {
      final app = await GinApp.onPhone(
        device,
        documents: device.dir,
        logs: logs,
      );
      addTearDown(app.session.dispose);
      return app.session;
    }

    /// Saves a game in progress, finishes one and logs its end.
    Future<void> play(AppSession s) async {
      final game = SavedGame(
        seed: 3,
        players: ['human', 'level1'],
        actions: ['pass'],
      );
      await s.games.save(game);
      await s.games.addFinished(game);
      s.log
          .ofGame('3')
          .onGameEnd(await playGame([GreedyPlayer(), GreedyPlayer()], 3), [
            'human',
            'bot',
          ]);
    }

    List<String> filesIn(Directory dir) => [
      for (final f in dir.listSync().whereType<File>()) f.uri.pathSegments.last,
    ]..sort();

    const gameFiles = [
      'current_game.json',
      'decisions.jsonl',
      'finished_games.jsonl',
    ];

    test('are kept in the logs folder, created if missing, and the export '
        'shares them from there', () async {
      final logs = Directory('${device.dir.path}/external/files/logs');
      final s = await session(() async => logs);
      expect(logs.existsSync(), isTrue);

      await play(s);
      expect(filesIn(logs), gameFiles);
      expect(filesIn(device.dir), isEmpty);

      expect(await s.log.export(), isTrue);
      expect(
        [for (final f in device.shares.single) f.path],
        ['${logs.path}/decisions.jsonl', '${logs.path}/finished_games.jsonl'],
      );
    });

    test('leave the settings and added models in the documents folder', () async {
      final logs = Directory('${device.dir.path}/logs');
      final s = await session(() async => logs);

      s.settings.showReasoningLive = !s.settings.showReasoningLive;
      await s.catalog.add(
        const ModelInfo(
          id: 'added',
          label: 'Added',
          uri: 'hf://a/b/c.gguf',
          approxMb: 1,
        ),
      );
      expect(filesIn(device.dir), ['added_models.json', 'settings.json']);
      expect(filesIn(logs), isEmpty);
    });

    test('are kept in the documents folder without a logs folder', () async {
      await play(await session(() async => null));
      expect(filesIn(device.dir), gameFiles);
    });

    test('are kept in the documents folder when the logs folder cannot be '
        'found', () async {
      await play(
        await session(() async => throw UnsupportedError('no such folder')),
      );
      expect(filesIn(device.dir), gameFiles);
    });

    test('are kept in the documents folder when the logs folder cannot be '
        'created', () async {
      final file = File('${device.dir.path}/a_file')..createSync();
      await play(await session(() async => Directory('${file.path}/logs')));
      expect(filesIn(device.dir), ['a_file', ...gameFiles]);
    });
  });

  testWidgets('Results opens from Home', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel(RegExp('^Results')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ResultsScreen), findsOneWidget);
  });

  testWidgets('screens show the model label, not its id', (tester) async {
    final m = testModels[1];
    await _pumpApp(
      tester,
      models: FakeModelStore(installed: {m.id}),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);
    await _tapTile(tester, _modelTile(m, 'Installed'));
    await tester.pumpAndSettle();

    expect(find.byType(TableScreen), findsOneWidget);
    expect(find.text(m.label), findsWidgets);
    expect(find.textContaining(m.id), findsNothing);
  });

  group('Choose opponent', () {
    Future<void> openSheet(WidgetTester tester) async {
      await _pumpApp(
        tester,
        models: FakeModelStore(installed: {testModels[1].id}),
        games: MemoryGameStore(),
        device: device,
      );
      await tester.tap(find.text('New game'));
      await tester.pumpAndSettle();
    }

    Finder header(String title) =>
        find.bySemanticsLabel(RegExp('^$title, \\d+\$'));

    Future<void> toggle(WidgetTester tester, String title) async {
      await tester.ensureVisible(header(title));
      await tester.pumpAndSettle();
      await tester.tap(header(title));
      await tester.pumpAndSettle();
    }

    testWidgets('offers exactly the three built-in bots', (tester) async {
      await openSheet(tester);
      expect(find.bySemanticsLabel('Bots, 3'), findsOneWidget);
      expect(
        [for (final bot in builtInBots) bot.label],
        ['Level 1 bot', 'Level 2 bot', 'Level 3 bot'],
      );
      final tops = [
        for (final bot in builtInBots) tester.getTopLeft(_opponentTile(bot)).dy,
      ];
      expect(tops[0], lessThan(tops[1]));
      expect(tops[1], lessThan(tops[2]));
      for (final bot in builtInBots) {
        expect(
          tester
              .widgetList<Text>(
                find.descendant(
                  of: _opponentTile(bot),
                  matching: find.byType(Text),
                ),
              )
              .map((t) => t.data),
          [bot.label, bot.description, bot.detail],
        );
      }
    });

    testWidgets('a tile reads its name, badge and description', (tester) async {
      await openSheet(tester);
      expect(
        find.bySemanticsLabel('${level1Bot.label}, ${level1Bot.description}'),
        findsOneWidget,
      );
      await toggle(tester, 'Models');
      expect(
        find.bySemanticsLabel(
          'Terse 0.8B, Installed, Picks moves without giving reasons.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('has a Models section with only a local model', (tester) async {
      const local = ModelInfo(
        id: 'local:mine.gguf',
        label: 'mine',
        uri: '/models/mine.gguf',
        approxMb: 535,
      );
      setPhoneView(tester);
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: MemoryLocalModels([local]),
      );
      await catalog.load();
      final downloads = ModelDownloads(
        store: FakeModelStore(installed: {local.id}),
        catalog: catalog,
        device: device,
      );
      addTearDown(downloads.dispose);
      await downloads.refresh();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: HomeScreen(
            roster: OpponentRoster(
              downloads: downloads,
              catalog: catalog,
              mode: () => AnswerMode.jsonReason,
            ),
            settings: Settings(),
            onPlay: (_) {},
            onModels: () {},
            onResults: () {},
            onWatch: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('New game'));
      await tester.pumpAndSettle();
      await toggle(tester, 'Models');

      expect(_modelTile(local, 'Installed'), findsOneWidget);
    });

    testWidgets('a model added by the user says so', (tester) async {
      const added = ModelInfo(
        id: 'hf://someone/Tiny-GGUF/Tiny.gguf',
        label: 'Tiny',
        uri: 'hf://someone/Tiny-GGUF/Tiny.gguf',
        approxMb: 100,
      );
      File('${device.dir.path}/added_models.json')
          .writeAsStringSync(jsonEncode([added.toJson()]));
      await openSheet(tester);
      await toggle(tester, 'Models');
      expect(find.text('Added by you'), findsOneWidget);
    });
  });

  test('settings default to reasons hidden and json_reason', () {
    final s = Settings.load(File('${device.dir.path}/settings.json'));
    expect(s.showReasoningLive, isFalse);
    expect(s.mode, AnswerMode.jsonReason);
  });

  test('showTakenCards defaults to false and survives a save and reload', () {
    final file = File('${device.dir.path}/settings.json');
    // Saved before there was such a setting.
    file.writeAsStringSync('{"show_reasoning_live":true}');
    final s = Settings.load(file);
    expect(s.showTakenCards, isFalse);
    s.showTakenCards = true;
    expect(file.readAsStringSync(), contains('"show_taken_cards":true'));
    final again = Settings.load(file);
    expect(again.showTakenCards, isTrue);
    expect(again.showGuess, isFalse);
  });

  test('showGuess defaults to false and survives a save and reload', () {
    final file = File('${device.dir.path}/settings.json');
    final s = Settings.load(file);
    expect(s.showGuess, isFalse);
    s.showGuess = true;
    expect(file.readAsStringSync(), contains('"show_guess":true'));
    final again = Settings.load(file);
    expect(again.showGuess, isTrue);
    expect(again.showReasoningLive, isFalse);
    expect(again.mode, AnswerMode.jsonReason);
  });

  test('showNeuralMoves defaults to false and survives a save and reload', () {
    final file = File('${device.dir.path}/settings.json');
    final s = Settings.load(file);
    expect(s.showNeuralMoves, isFalse);
    s.showNeuralMoves = true;
    expect(file.readAsStringSync(), contains('"show_neural_moves":true'));
    final again = Settings.load(file);
    expect(again.showNeuralMoves, isTrue);
    expect(again.showGuess, isFalse);
    expect(again.level3Moves, isFalse);
  });

  test('reviewHands defaults to true and survives a save and reload', () {
    final file = File('${device.dir.path}/settings.json');
    expect(Settings.load(file).reviewHands, isTrue);
    // Saved before there was such a setting.
    file.writeAsStringSync('{"show_guess":true}');
    final s = Settings.load(file);
    expect(s.reviewHands, isTrue);
    s.reviewHands = false;
    expect(file.readAsStringSync(), contains('"review_hands":false'));
    expect(Settings.load(file).reviewHands, isFalse);
  });

  test('level3Moves is saved as level3_moves', () {
    final file = File('${device.dir.path}/settings.json');
    Settings.load(file).level3Moves = true;
    expect(file.readAsStringSync(), contains('"level3_moves":true'));
    expect(Settings.load(file).level3Moves, isTrue);
  });

  group('in landscape', () {
    Future<void> show(
      WidgetTester tester, {
      Size size = landscapePhone,
      EdgeInsets insets = landscapeInsets,
      double textScale = 1,
      String? busy,
    }) async {
      await loadAppFonts(tester);
      setPhoneView(tester, size: size, insets: insets);
      final catalog = ModelCatalog(file: MemoryAddedModelsFile());
      final downloads = ModelDownloads(
        store: FakeModelStore(),
        catalog: catalog,
        device: device,
      );
      addTearDown(downloads.dispose);
      await pumpThemed(
        tester,
        HomeScreen(
          roster: OpponentRoster(
            downloads: downloads,
            catalog: catalog,
            mode: () => AnswerMode.jsonReason,
          ),
          settings: Settings(),
          onPlay: (_) {},
          onModels: () {},
          onResults: () {},
          onWatch: () {},
          continueDetail: 'Hand 3 vs Terse 0.8B · you 42, Terse 0.8B 31',
          onContinue: () {},
          busy: busy,
        ),
        textScale: textScale,
      );
      await tester.pump();
    }

    Finder tile(String label) => find.bySemanticsLabel(RegExp('^$label'));
    const tiles = [
      'New game',
      'Watch a match',
      'Results',
      'Models',
      'Continue game',
    ];

    testWidgets('all tiles show without scrolling', (tester) async {
      await show(tester, busy: 'Loading Terse 0.8B');
      expect(tester.takeException(), isNull);
      for (final label in [...tiles, 'Settings']) {
        expectOnScreen(tester, tile(label), tappable: true);
      }
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
      expect(scroll.position.maxScrollExtent, 0);

      // The title at the left of the tiles, what the app does under New game.
      final title = tester.getRect(find.textContaining('Gin Rummy'));
      for (final label in tiles) {
        expect(tester.getRect(tile(label)).left, greaterThan(title.right));
      }
      final busy = tester.getRect(find.text('Loading Terse 0.8B'));
      expect(busy.top, greaterThan(tester.getRect(tile('New game')).bottom));
      expect(busy.bottom, lessThan(tester.getRect(tile('Watch')).top));
      final results = tester.getRect(tile('Results'));
      final models = tester.getRect(tile('Models'));
      expect(results.top, models.top);
      expect(results.right, lessThan(models.left));
    });

    testWidgets('both columns are centred vertically', (tester) async {
      await show(tester);
      const middle = (419 - 20) / 2;
      final left = tester
          .getRect(find.bySemanticsLabel('Settings'))
          .expandToInclude(
            tester.getRect(find.textContaining('Play gin rummy')),
          );
      final right = tester
          .getRect(tile('New game'))
          .expandToInclude(tester.getRect(tile('Continue game')));
      expect(left.center.dy, closeTo(middle, 12));
      expect(right.center.dy, closeTo(middle, 1));
    });

    for (final (:size, :insets, :textScale) in landscapeCases) {
      testWidgets('nothing overflows on ${size.width.round()}x'
          '${size.height.round()} at text scale $textScale', (tester) async {
        await show(
          tester,
          size: size,
          insets: insets,
          textScale: textScale,
          busy: 'Loading Terse 0.8B',
        );
        expect(tester.takeException(), isNull);
        for (final label in tiles) {
          await tester.ensureVisible(tile(label));
          await tester.pump();
          expectOnScreen(tester, tile(label), tappable: true);
        }
      });
    }
  });
}
