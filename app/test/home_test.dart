import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/app_session.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/pacing.dart';
import 'package:gin_app/src/models/background_teacher.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/models_screen.dart';
import 'package:gin_app/src/ui/results_screen.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_app_session.dart';
import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/fake_pacing.dart';
import 'support/memory_decision_log.dart';
import 'support/positions.dart';

Future<void> _pumpApp(
  WidgetTester tester, {
  required FakeModelStore models,
  required GameStore games,
  required FakeDeviceServices device,
  MemoryDecisionLog? log,
  int? seed,
  Pacing pacing = const InstantPacing(),
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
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

/// The tile of the opponent [name] where one is picked: its label goes on
/// with its level or badge.
Finder _opponentTile(String name) => find.bySemanticsLabel(
  RegExp(
    '^${RegExp.escape(name)}, '
    '(Easy|Medium|Hard|Hardest|Installed|Not downloaded), ',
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
  await tester.tap(_opponentTile('Greedy bot'));
  await tester.pumpAndSettle();
  expect(find.byType(TableScreen), findsOneWidget);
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
      SavedGame(seed: 7, players: ['human', 'greedy'], actions: [first]),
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
  });

  for (final (bot, engine) in [
    (builtInBots[0], isA<GreedyPlayer>()),
    (builtInBots[1], isA<CarefulPlayer>()),
    (builtInBots[2], isA<NetPlayer>()),
    (builtInBots[3], isA<BackgroundTeacher>()),
  ]) {
    testWidgets('new game against the ${bot.label} opens the table', (
      tester,
    ) async {
      // Starts as on the phone, which readies the Neural bot.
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
      await tester.ensureVisible(_opponentTile(bot.label));
      await tester.pumpAndSettle();
      await tester.tap(_opponentTile(bot.label));
      await tester.pumpAndSettle();

      expect(find.byType(TableScreen), findsOneWidget);
      final c = tester.widget<TableScreen>(find.byType(TableScreen)).controller;
      expect(c.state.seed, 3);
      expect(c.seats[1].kind, 'bot');
      expect(c.seats[1].player, engine);
      expect(find.text(bot.label), findsOneWidget);
      expect(device.isAwake, isTrue);
    });
  }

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
    // The bot's whole turn after two passes: a draw, a wait, a discard.
    c.act(const PassUpcard());
    await tester.pump();
    c.act(const DrawStock());
    await tester.pump();
    c.act(c.humanLegal.whereType<Discard>().first);
    await tester.pump();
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
      models: FakeModelStore(installed: {modelCatalog[1].id}),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await _openModels(tester);

    for (final m in modelCatalog) {
      final badge = m == modelCatalog[1] ? 'Installed' : 'Not downloaded';
      expect(_modelTile(m, badge), findsOneWidget);
    }
    // The bots come first.
    final tops = [
      for (final tile in [
        _opponentTile('Greedy bot'),
        _opponentTile('Teacher bot'),
        _modelTile(modelCatalog[0], 'Not downloaded'),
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
        _modelTile(modelCatalog.last, 'Not downloaded'),
        _modelTile(added, 'Installed'),
      ])
        tester.getTopLeft(tile).dy,
    ];
    expect(tops[0], lessThan(tops[1]));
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
    // Gemma 4 E2B gives reasons; Qwen3.5 0.8B plays in score mode.
    final models = FakeModelStore(installed: {modelCatalog[0].id});
    final m = modelCatalog[0];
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
    expect(c.seats[1].kind, 'llm');
    expect(c.seats[1].name, m.id);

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
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        GinApp(
          session: fakeSession(device: device, settings: Settings(mode: mode)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('New game'));
      await tester.pumpAndSettle();
      await _openModels(tester);
      // Qwen3.5 0.8B always plays in score mode; Gemma 4 E2B has no fixed mode.
      expect(find.text('~530 MB · No reasons'), findsOneWidget);
      expect(
        find.text('~3100 MB · No reasons'),
        mode == AnswerMode.score ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('~3100 MB'),
        mode == AnswerMode.score ? findsNothing : findsOneWidget,
      );
      expect(find.text(greedyBot.description), findsOneWidget);
    });
  }

  testWidgets('the table says a model plays without reasons under the app '
      'mode', (tester) async {
    final m = modelCatalog[1];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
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
    await _tapTile(tester, _opponentTile(m.label));
    await tester.pumpAndSettle();

    expect(find.byType(TableScreen), findsOneWidget);
    expect(find.text('This model plays without reasons.'), findsOneWidget);
  });

  for (final showGuess in [false, true]) {
    testWidgets('the table gets the setting to show the guess: $showGuess', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        GinApp(
          session: fakeSession(
            device: device,
            settings: Settings(showGuess: showGuess),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _playBot(tester);
      expect(
        tester.widget<TableScreen>(find.byType(TableScreen)).showGuess,
        showGuess,
      );
    });
  }

  for (final (show, deals) in [(false, 160), (true, 640)]) {
    testWidgets("the table gets the Teacher's settings: $show, $deals", (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        GinApp(
          session: fakeSession(
            device: device,
            settings: Settings(showTeacher: show, teacherDeals: deals),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _playBot(tester);
      final table = tester.widget<TableScreen>(find.byType(TableScreen));
      expect((table.showTeacher, table.teacherDeals), (show, deals));
    });
  }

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
      models: FakeModelStore(installed: {modelCatalog[1].id, added.id}),
      games: MemoryGameStore(),
      device: device,
    );
    expect(
      find.text(
        '2 on device · ${modelCatalog[1].approxMb + added.approxMb} MB',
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
        models: FakeModelStore(installed: {modelCatalog[0].id}),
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
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isFalse);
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
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
  });

  testWidgets('the settings sheet ends with a Debug section, its switch off', (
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
    expect(find.text('Debug'), findsOneWidget);
    expect(find.text("Show opponent's guess"), findsOneWidget);
    expect(
      find.text('How likely the opponent thinks you hold each card'),
      findsOneWidget,
    );
    // Below the answer modes.
    expect(
      tester.getTopLeft(find.text('Debug')).dy,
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

  testWidgets("the Debug section has the Teacher's switch off, the deals "
      'hidden until it is on', (tester) async {
    await _pumpApp(
      tester,
      models: FakeModelStore(),
      games: MemoryGameStore(),
      device: device,
    );
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    const title = "Show Teacher's values";
    expect(find.text(title), findsOneWidget);
    expect(
      find.text(
        "Points the Teacher expects for each of your moves; its move is marked",
      ),
      findsOneWidget,
    );
    // Below the guess's switch.
    expect(
      tester.getTopLeft(find.text(title)).dy,
      greaterThan(tester.getTopLeft(find.text("Show opponent's guess")).dy),
    );
    final teacherSwitch = find.descendant(
      of: find.bySemanticsLabel(title),
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(teacherSwitch).value, isFalse);
    const slower = '640 is steadier but about 4× slower (around 40 s a move)';
    expect(find.text(slower), findsNothing);
    expect(find.text('640'), findsNothing);

    await tester.tap(find.bySemanticsLabel(title));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(teacherSwitch).value, isTrue);
    expect(find.text(slower), findsOneWidget);
    expect(find.text('160'), findsOneWidget);
    expect(find.text('640'), findsOneWidget);
    var saved = Settings.load(File('${device.dir.path}/settings.json'));
    expect(saved.showTeacher, isTrue);
    expect(saved.teacherDeals, 160);
    expect(saved.showGuess, isFalse);

    await tester.ensureVisible(find.text('640'));
    await tester.tap(find.text('640'));
    await tester.pumpAndSettle();
    saved = Settings.load(File('${device.dir.path}/settings.json'));
    expect(saved.teacherDeals, 640);
  });

  testWidgets('screen stays awake while a download outlives a game', (
    tester,
  ) async {
    final models = FakeModelStore();
    final m = modelCatalog[0];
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
    final m = modelCatalog[0];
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
    final m = modelCatalog[1];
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
    // Gemma 4 E2B gives reasons; Qwen3.5 0.8B plays in score mode.
    final m = modelCatalog[0];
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
    final m = modelCatalog[1];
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
    expect(c.seats[1].kind, 'llm');
    expect(c.seats[1].name, m.id);
  });

  testWidgets('continue against a model no longer installed opens Models', (
    tester,
  ) async {
    final m = modelCatalog[1];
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
    final m = modelCatalog[1];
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
    final m = modelCatalog[1];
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
    final m = modelCatalog[0];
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
    ).writeAsStringSync('{"show_reasoning_live":true}');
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
    expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
    await _back(tester);

    await tester.tap(find.bySemanticsLabel(RegExp('^Results')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.bySemanticsLabel('Export log'));
    await tester.pump();
    expect([for (final f in device.shares.single) f.path], [log.path]);
  });

  test('the app on the phone can create the Neural bot', () async {
    final app = await GinApp.onPhone(
      device,
      documents: device.dir,
      logs: () async => null,
    );
    addTearDown(app.session.dispose);
    expect(botById('neural')!.newPlayer(), isA<NetPlayer>());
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
        players: ['human', 'greedy'],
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
    final m = modelCatalog[1];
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
        models: FakeModelStore(installed: {modelCatalog[1].id}),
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

    testWidgets('shows the Neural bot between Careful and Teacher, with its '
        'level and description', (tester) async {
      await openSheet(tester);
      const neural =
          'A small neural network that learned from 500,000 Teacher moves. '
          'Close to the Teacher, but answers at once.';
      final tops = [
        for (final name in ['Careful bot', 'Neural bot', 'Teacher bot'])
          tester.getTopLeft(_opponentTile(name)).dy,
      ];
      expect(tops[0], lessThan(tops[1]));
      expect(tops[1], lessThan(tops[2]));
      expect(find.text(neural), findsOneWidget);
      expect(find.text('Hard'), findsOneWidget);
      expect(find.text('Built in · instant'), findsNWidgets(3));
      expect(find.text('Built in · up to 10 s a move'), findsOneWidget);
    });

    testWidgets('a tile reads its name, level and description', (tester) async {
      await openSheet(tester);
      expect(
        find.bySemanticsLabel(
          'Greedy bot, Easy, Knocks the moment it can and never waits for '
          'gin. Good for learning the rules.',
        ),
        findsOneWidget,
      );
      await toggle(tester, 'Models');
      expect(
        find.bySemanticsLabel(
          'Qwen3.5 0.8B, Installed, A small, fast language model from '
          'Alibaba. Picks moves without giving reasons.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('Bots start open and Models closed, with the names of the '
        'closed one', (tester) async {
      await openSheet(tester);
      expect(
        tester.getSemantics(header('Bots')),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );
      expect(
        tester.getSemantics(header('Models')),
        isSemantics(
          isButton: true,
          hasTapAction: true,
          hasExpandedState: true,
          isExpanded: false,
        ),
      );
      expect(_opponentTile('Neural bot'), findsOneWidget);
      expect(_opponentTile('Gemma 4 E2B'), findsNothing);
      expect(find.text('Gemma 4 E2B, Qwen3.5 0.8B'), findsOneWidget);
    });

    testWidgets('tapping a header shows or hides its tiles', (tester) async {
      await openSheet(tester);
      await toggle(tester, 'Models');
      expect(
        tester.getSemantics(header('Models')),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );
      expect(_opponentTile('Gemma 4 E2B'), findsOneWidget);
      expect(find.text('Gemma 4 E2B, Qwen3.5 0.8B'), findsNothing);

      await toggle(tester, 'Bots');
      expect(_opponentTile('Greedy bot'), findsNothing);
      expect(
        find.text('Greedy bot, Careful bot, Neural bot, Teacher bot'),
        findsOneWidget,
      );

      await toggle(tester, 'Models');
      expect(_opponentTile('Gemma 4 E2B'), findsNothing);
      expect(find.text('Gemma 4 E2B, Qwen3.5 0.8B'), findsOneWidget);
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

  test('showTeacher defaults to false and teacherDeals to 160; both survive '
      'a save and reload', () {
    final file = File('${device.dir.path}/settings.json');
    final s = Settings.load(file);
    expect(s.showTeacher, isFalse);
    expect(s.teacherDeals, 160);
    s.showTeacher = true;
    s.teacherDeals = 640;
    final saved = file.readAsStringSync();
    expect(saved, contains('"show_teacher":true'));
    expect(saved, contains('"teacher_deals":640'));
    final again = Settings.load(file);
    expect(again.showTeacher, isTrue);
    expect(again.teacherDeals, 640);
    expect(again.showGuess, isFalse);
  });

  for (final stored in ['320', '0', '"640"', 'null']) {
    test('a stored teacher_deals of $stored reads as 160', () {
      final file = File('${device.dir.path}/settings.json')
        ..writeAsStringSync('{"show_teacher":true,"teacher_deals":$stored}');
      final s = Settings.load(file);
      expect(s.teacherDeals, 160);
      expect(s.showTeacher, isTrue);
    });
  }
}
