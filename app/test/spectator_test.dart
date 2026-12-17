import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/models/opponent.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_app/src/ui/action_text.dart';
import 'package:gin_app/src/ui/game_flow.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/home_screen.dart';
import 'package:gin_app/src/ui/match_setup.dart';
import 'package:gin_app/src/ui/seat_header.dart';
import 'package:gin_app/src/ui/spectator_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/memory_added_models_file.dart';

final _qwen = modelCatalog.firstWhere((m) => m.id == 'qwen3.5-0.8b');
final _gemma = modelCatalog.firstWhere((m) => m.id == 'gemma-4-e2b');

/// Holds every model load until [gate] completes; [opens] counts the loads.
class _GatedModelStore extends ScriptedModelStore {
  _GatedModelStore({super.installed});

  final gate = Completer<void>();
  int opens = 0;

  @override
  Future<LlmClient> open(
    ModelInfo m, {
    Set<String> alongside = const {},
  }) async {
    opens++;
    await gate.future;
    return super.open(m, alongside: alongside);
  }
}

/// Passes the upcard, then [takes] the discard or draws from the stock, and
/// discards its first legal card.
class _DrawingBot implements Player {
  _DrawingBot({required this.takes});

  final bool takes;

  @override
  String get name => 'drawing';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    return Decision(
      legal.firstWhere(
        (a) =>
            a is PassUpcard ||
            (takes ? a is TakeDiscard : a is DrawStock) ||
            a is Discard,
        // The stock is the only draw after two passes.
        orElse: () => const DrawStock(),
      ),
    );
  }
}

/// Plays its first legal move without a reason, timed as a model's would be.
class _Unreasoned implements Player {
  @override
  String get name => 'unreasoned';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      Decision(
        legal.first,
        meta: const {
          'latency_ms': {'total': 600},
        },
      );
}

/// A JSON reply naming the first choice, with [reason].
String _valid(LlmRequest r, String reason) =>
    jsonEncode({'reason': reason, 'action': r.choices.first});

/// Qwen against Gemma, both LLM players over [store]'s clients.
Future<GameController> _match(ScriptedModelStore store, {int seed = 1}) async {
  final seats = <SeatInfo>[];
  for (final m in [_qwen, _gemma]) {
    final client = await store.open(
      m,
      alongside: {for (final s in seats) s.name},
    );
    seats.add(
      SeatInfo(
        name: m.id,
        kind: 'llm',
        player: LlmPlayer(
          client: client,
          mode: AnswerMode.jsonReason,
          gameSeed: seed,
        ),
      ),
    );
  }
  return GameController(seats: seats, seed: seed, store: MemoryGameStore());
}

Future<void> _show(WidgetTester tester, GameController c) =>
    _showHome(
      tester,
      SpectatorScreen(controller: c, catalog: builtInCatalog()),
    );

/// The screen inside its [GameFlow], as the app shows it: hand results come
/// up, and unmounting disposes [c].
Future<void> _showFlow(WidgetTester tester, GameController c) => _showHome(
  tester,
  GameFlow(
    controller: c,
    catalog: builtInCatalog(),
    autoContinue: const Duration(seconds: 3),
    screen: SpectatorScreen(controller: c, catalog: builtInCatalog()),
  ),
);

Future<void> _showHome(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: home));
  await tester.pump();
}

/// Unmounts the screen and stops the controller so no timer is left.
Future<void> _close(WidgetTester tester, GameController c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
  await tester.pump(const Duration(seconds: 4));
}

/// Unmounts a [_showFlow], which disposes its controller.
Future<void> _closeFlow(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 4));
}

final _step = find.bySemanticsLabel('Step one move');

Future<void> _tapStep(WidgetTester tester) async {
  await tester.tap(_step);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  testWidgets('both hands are face up', (tester) async {
    final c = await _match(ScriptedModelStore());
    c.pause();
    await _show(tester, c);
    for (final seat in [0, 1]) {
      expect(c.state.hands[seat], hasLength(10));
      for (final card in c.state.hands[seat]) {
        expect(
          find.bySemanticsLabel(card.toString()),
          findsWidgets,
          reason: '$card of seat $seat is not face up',
        );
      }
    }
    expect(find.bySemanticsLabel('Face-down card'), findsNothing);
    expect(find.text('Qwen3.5 0.8B'), findsOneWidget);
    expect(find.text('Gemma 4 E2B'), findsOneWidget);
    await _close(tester, c);
  });

  testWidgets("bubbles show each seat's last reason", (tester) async {
    final store = ScriptedModelStore(
      clients: {
        _qwen.id: ScriptedAppLlmClient(
          _qwen.id,
          (r, n) => _valid(r, 'Qwen likes runs $n'),
        ),
        _gemma.id: ScriptedAppLlmClient(
          _gemma.id,
          (r, n) => _valid(r, 'Gemma keeps low cards $n'),
        ),
      },
    );
    final c = await _match(store);
    c.pause();
    await _show(tester, c);
    for (var i = 0; i < 10 && c.lastDecision.length < 2; i++) {
      await _tapStep(tester);
    }
    expect(c.lastDecision.keys, containsAll([0, 1]));
    for (final seat in [0, 1]) {
      final d = c.lastDecision[seat]!;
      expect(find.textContaining(d.reason!), findsOneWidget);
      expect(find.textContaining(describeAction(d.action)), findsWidgets);
    }
    // One more move replaces the mover's reason.
    final mover = c.state.turn;
    final old = c.lastDecision[mover]!.reason!;
    await _tapStep(tester);
    expect(find.textContaining(old), findsNothing);
    expect(find.textContaining(c.lastDecision[mover]!.reason!), findsOneWidget);
    await _close(tester, c);
  });

  testWidgets("a bubble's move stays on one line", (tester) async {
    final c = await _match(ScriptedModelStore());
    c.pause();
    await _show(tester, c);
    final mover = c.state.turn;
    await _tapStep(tester);
    final action = describeAction(c.lastDecision[mover]!.action);
    final move = tester.widget<Text>(find.textContaining('$action · '));
    expect(move.maxLines, 1);
    await _close(tester, c);
  });

  testWidgets('a model that gives no reasons shows its move and time', (
    tester,
  ) async {
    final c = GameController(
      seats: [
        SeatInfo(name: _qwen.id, kind: 'llm', player: _Unreasoned()),
        SeatInfo(name: _gemma.id, kind: 'llm', player: _Unreasoned()),
      ],
      seed: 1,
      store: MemoryGameStore(),
    )..pause();
    await _show(tester, c);
    final mover = c.state.turn;
    await _tapStep(tester);
    final d = c.lastDecision[mover]!;
    expect(d.reason, isNull);
    expect(find.text('No reason given'), findsOneWidget);
    expect(
      find.textContaining('${describeAction(d.action)} · 0.6 s'),
      findsOneWidget,
    );
    await _close(tester, c);
  });

  testWidgets("each seat's draw source stays with its discard", (tester) async {
    // Seat 0 takes every discard, seat 1 draws from the stock.
    final c = GameController(
      seats: [
        SeatInfo(
          name: 'Greedy bot',
          kind: 'bot',
          player: _DrawingBot(takes: true),
        ),
        SeatInfo(
          name: 'Greedy bot',
          kind: 'bot',
          player: _DrawingBot(takes: false),
        ),
      ],
      seed: 1,
      store: MemoryGameStore(),
    )..pause();
    await _show(tester, c);
    while (c.state.history.where((e) => e.action is Discard).length < 4) {
      await _tapStep(tester);
    }
    final h = c.state.history;
    final took = h.lastWhere((e) => e.action is TakeDiscard);
    expect(took.seat, 0);
    Action discardOf(int seat) =>
        h.lastWhere((e) => e.seat == seat && e.action is Discard).action;
    final card = (took.action as TakeDiscard).card;
    final first = (discardOf(0) as Discard).card;
    final second = (discardOf(1) as Discard).card;
    final moves = [
      find.textContaining('Took $card from the discard. Discarded $first.'),
      find.textContaining('Drew from the stock. Discarded $second.'),
    ];
    for (final move in moves) {
      expect(move, findsOneWidget);
      // Room for both parts and the time on a phone.
      expect(tester.widget<Text>(move).maxLines, 2);
    }
    await _close(tester, c);
  });

  testWidgets('pause and step', (tester) async {
    final c = await _match(ScriptedModelStore());
    await _show(tester, c);
    await tester.pump(const Duration(seconds: 2));
    expect(c.decisions, isNotEmpty);

    await tester.tap(find.bySemanticsLabel('Pause'));
    await tester.pump(const Duration(seconds: 1));
    expect(c.paused, isTrue);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    final n = c.decisions.length;
    await tester.pump(const Duration(seconds: 5));
    expect(c.decisions, hasLength(n));

    await _tapStep(tester);
    expect(c.decisions, hasLength(n + 1));
    expect(c.paused, isTrue);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump(const Duration(seconds: 2));
    expect(c.paused, isFalse);
    expect(c.decisions.length, greaterThan(n + 1));
    await _close(tester, c);
  });

  testWidgets('speed buttons change the delay', (tester) async {
    final c = await _match(ScriptedModelStore());
    await _show(tester, c);
    await tester.pump(const Duration(milliseconds: 300));
    final n1 = c.decisions.length;
    await tester.pump(const Duration(milliseconds: 1200));
    final at1 = c.decisions.length - n1;

    await tester.tap(find.text('4×'));
    await tester.pump();
    expect(c.speed, 4);
    final n4 = c.decisions.length;
    await tester.pump(const Duration(milliseconds: 1200));
    final at4 = c.decisions.length - n4;
    expect(at4, greaterThan(at1 * 2), reason: '1×: $at1 moves, 4×: $at4');

    await tester.tap(find.text('2×'));
    await tester.pump();
    expect(c.speed, 2);
    await tester.tap(find.text('1×'));
    await tester.pump();
    expect(c.speed, 1);
    await _close(tester, c);
  });

  testWidgets('counters count illegal and fallback decisions', (tester) async {
    // Gemma: an unreadable reply then a good one (illegal, no fallback), then
    // two unreadable replies (illegal, fallback), then good ones.
    final gemma = ScriptedAppLlmClient(
      _gemma.id,
      (r, n) => switch (n) {
        0 || 2 || 3 => 'no idea',
        _ => _valid(r, 'Gemma $n'),
      },
    );
    final store = ScriptedModelStore(
      clients: {
        _qwen.id: ScriptedAppLlmClient(_qwen.id, (r, n) => _valid(r, 'Q $n')),
        _gemma.id: gemma,
      },
    );
    final c = await _match(store);
    c.pause();
    await _show(tester, c);
    expect(
      find.text('Move 0 · 0.0s/move · illegal 0 / 0 fallback'),
      findsOneWidget,
    );
    for (var i = 0; i < 20 && gemma.requests < 4; i++) {
      await _tapStep(tester);
    }
    expect(gemma.requests, 4);
    final moves = c.decisions.length;
    expect(find.textContaining('Move $moves · '), findsOneWidget);
    expect(find.textContaining('illegal 2 / 1 fallback'), findsOneWidget);
    await _close(tester, c);
  });

  testWidgets('leaving the screen pauses', (tester) async {
    final c = await _match(ScriptedModelStore());
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    SpectatorScreen(controller: c, catalog: builtInCatalog()),
              ),
            ),
            child: const Text('Watch'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Watch'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(c.decisions, isNotEmpty);
    expect(c.paused, isFalse);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SpectatorScreen), findsNothing);
    expect(c.paused, isTrue);
    final n = c.decisions.length;
    await tester.pump(const Duration(seconds: 5));
    expect(c.decisions, hasLength(n));
    await _close(tester, c);
  });

  testWidgets('sending the app to the background pauses', (tester) async {
    final c = await _match(ScriptedModelStore());
    await _show(tester, c);
    await tester.pump(const Duration(seconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(const Duration(seconds: 1));
    expect(c.paused, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(c.paused, isTrue, reason: 'the viewer resumes it by hand');
    await _close(tester, c);
  });

  group('hand result', () {
    GameController bots() => GameController(
      seats: [
        SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
        SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
      ],
      seed: 1,
      store: MemoryGameStore(),
    );

    testWidgets('continues after 3 s', (tester) async {
      final c = bots()..setSpeed(4);
      await _showFlow(tester, c);
      for (var i = 0; i < 1000 && c.lastHandResult == null; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(c.state.phase, Phase.handOver);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(HandResultScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(HandResultScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(HandResultScreen), findsNothing);
      expect(c.state.handNo, 2);
      await _closeFlow(tester);
    });

    testWidgets('waits for Next hand while paused', (tester) async {
      final c = bots()..pause();
      await _showFlow(tester, c);
      for (var i = 0; i < 300 && c.lastHandResult == null; i++) {
        await _tapStep(tester);
      }
      expect(c.state.phase, Phase.handOver);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(HandResultScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.byType(HandResultScreen), findsOneWidget);
      expect(c.state.handNo, 1);
      await tester.tap(find.text('Next hand'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(HandResultScreen), findsNothing);
      expect(c.state.handNo, 2);
      await _closeFlow(tester);
    });

    testWidgets("the last hand's moves keep their draw in the next hand", (
      tester,
    ) async {
      final c = bots()..pause();
      await _showFlow(tester, c);
      for (var i = 0; i < 300 && c.lastHandResult == null; i++) {
        await _tapStep(tester);
      }
      expect(c.state.phase, Phase.handOver);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Next hand'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(HandResultScreen), findsNothing);
      expect(c.state.handNo, 2);
      expect(c.state.history, isEmpty);
      for (final move in [
        'Drew from the stock. Discarded 9♣.',
        'Drew from the stock. Knocked, discarding 5♦.',
      ]) {
        expect(find.textContaining(move), findsOneWidget);
      }

      // The new hand's first move, a pass or the upcard, has no draw before it.
      final mover = c.state.turn;
      await _tapStep(tester);
      final first = describeAction(c.lastDecision[mover]!.action);
      expect(find.text(first), findsOneWidget);
      await _closeFlow(tester);
    });
  });

  testWidgets("a model against a bot: the hand result shows the model's "
      'reasons', (tester) async {
    final store = ScriptedModelStore(
      clients: {
        _qwen.id: ScriptedAppLlmClient(
          _qwen.id,
          (r, n) => _valid(r, 'Qwen says $n'),
        ),
      },
    );
    final c = GameController(
      seats: [
        SeatInfo(
          name: _qwen.id,
          kind: 'llm',
          player: LlmPlayer(
            client: await store.open(_qwen),
            mode: AnswerMode.jsonReason,
            gameSeed: 1,
          ),
        ),
        SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
      ],
      seed: 1,
      store: MemoryGameStore(),
    )..pause();
    await _showFlow(tester, c);
    for (var i = 0; i < 300 && c.lastHandResult == null; i++) {
      await _tapStep(tester);
    }
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(HandResultScreen), findsOneWidget);
    expect(find.text('How Qwen3.5 0.8B played the hand'), findsOneWidget);
    expect(find.textContaining('“Qwen says 0”'), findsOneWidget);
    expect(find.textContaining('played the hand'), findsOneWidget);
    await _closeFlow(tester);
  });

  testWidgets('seat 1 has the amber accent, seat 2 the teal one', (
    tester,
  ) async {
    final c = await _match(ScriptedModelStore());
    c.pause();
    await _show(tester, c);
    final headers = tester
        .widgetList<SeatHeader>(find.byType(SeatHeader))
        .toList();
    expect(headers, hasLength(2));
    expect(headers[0].accent, AppColors.amber);
    expect(headers[1].accent, AppColors.teal);
    // The score takes the seat's colour, as in the mockup.
    for (final (i, h) in headers.indexed) {
      final score = tester.widget<Text>(
        find.descendant(
          of: find.byWidget(h),
          matching: find.text('Score ${h.score}'),
        ),
      );
      expect(score.style!.color, i == 0 ? AppColors.amber : AppColors.teal);
    }
    await _close(tester, c);
  });

  group('MatchSetup', () {
    Future<(Opponent, Opponent)?> pick(
      WidgetTester tester,
      Set<String> installed, {
      List<String> taps = const [],
      VoidCallback? onModels,
      List<ModelInfo> added = const [],
    }) async {
      final device = FakeDeviceServices();
      addTearDown(device.dispose);
      final catalog = builtInCatalog();
      for (final m in added) {
        await tester.runAsync(() => catalog.add(m));
      }
      final downloads = ModelDownloads(
        store: FakeModelStore(installed: installed),
        catalog: catalog,
        device: device,
      );
      await tester.runAsync(downloads.refresh);
      (Opponent, Opponent)? started;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: MatchSetup(
            downloads: downloads,
            catalog: catalog,
            onStart: (a, b) => started = (a, b),
            onModels: onModels ?? () {},
          ),
        ),
      );
      await tester.pump();
      for (final t in taps) {
        await tester.tap(find.bySemanticsLabel(t));
        await tester.pump();
      }
      if (find.bySemanticsLabel('Start').evaluate().isNotEmpty) {
        await tester.tap(find.bySemanticsLabel('Start'));
        await tester.pump();
      }
      return started;
    }

    testWidgets('starts the first installed model against the Greedy bot', (
      tester,
    ) async {
      expect(await pick(tester, {_qwen.id}), (_qwen, greedyBot));
    });

    testWidgets('starts two picked models', (tester) async {
      expect(
        await pick(
          tester,
          {_qwen.id, _gemma.id},
          taps: ['Seat 1: Qwen3.5 0.8B', 'Seat 2: Gemma 4 E2B'],
        ),
        (_qwen, _gemma),
      );
    });

    testWidgets('an installed added model can be picked', (tester) async {
      const added = ModelInfo(
        id: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
        label: 'Tiny Q4_K_M',
        uri: 'hf://someone/Tiny-GGUF/Tiny-Q4_K_M.gguf',
        approxMb: 120,
      );
      expect(
        await pick(
          tester,
          {_qwen.id, added.id},
          added: [added],
          taps: ['Seat 2: ${added.label}'],
        ),
        (_qwen, added),
      );
    });

    testWidgets('each bot can be picked for either seat against a model', (
      tester,
    ) async {
      for (final bot in builtInBots) {
        expect(await pick(tester, {_qwen.id}, taps: ['Seat 2: ${bot.label}']), (
          _qwen,
          bot,
        ));
        await tester.pumpWidget(const SizedBox());
        expect(
          await pick(
            tester,
            {_qwen.id},
            taps: ['Seat 1: ${bot.label}', 'Seat 2: Qwen3.5 0.8B'],
          ),
          (bot, _qwen),
        );
        expect(find.text(bot.detail), findsNWidgets(2));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('any two bots start against each other', (tester) async {
      for (final first in builtInBots) {
        for (final second in builtInBots) {
          expect(
            await pick(
              tester,
              {_qwen.id},
              taps: ['Seat 1: ${first.label}', 'Seat 2: ${second.label}'],
            ),
            (first, second),
          );
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('without models it sends you to Models', (tester) async {
      var opened = false;
      expect(await pick(tester, {}, onModels: () => opened = true), isNull);
      expect(find.text('Download a model first'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Models'));
      expect(opened, isTrue);
    });
  });

  testWidgets('MatchSetup shows the loading model and disables Start', (
    tester,
  ) async {
    final models = _GatedModelStore(installed: {_qwen.id});
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      GinApp(models: models, games: MemoryGameStore(), device: device, seed: 3),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch a match'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Start'));
    await tester.pump();
    expect(find.byType(MatchSetup), findsOneWidget);
    expect(find.text('Loading Qwen3.5 0.8B…'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Start')),
      isSemantics(isButton: true, isEnabled: false, hasEnabledState: true),
    );
    await tester.tap(find.bySemanticsLabel('Start'));
    await tester.pump();
    expect(models.opens, 1);

    models.gate.complete();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SpectatorScreen), findsOneWidget);
    expect(find.text('Loading Qwen3.5 0.8B…'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Watch a match plays it awake and keeps the saved game', (
    tester,
  ) async {
    final models = ScriptedModelStore(installed: {_qwen.id, _gemma.id});
    final games = MemoryGameStore();
    await games.save(
      SavedGame(seed: 5, players: ['human', 'greedy'], actions: const []),
    );
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      GinApp(models: models, games: games, device: device, seed: 3),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Watch a match'));
    await tester.pumpAndSettle();
    expect(find.byType(MatchSetup), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Seat 1: Qwen3.5 0.8B'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Seat 2: Gemma 4 E2B'));
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Start'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SpectatorScreen), findsOneWidget);
    expect(models.opened, containsAll([_qwen.id, _gemma.id]));
    expect(device.isAwake, isTrue);
    await tester.pump(const Duration(seconds: 3));

    final log = File('${device.dir.path}/decisions.jsonl');
    expect(log.existsSync(), isTrue);
    expect(log.readAsStringSync(), contains(_gemma.id));
    final decisions = [
      for (final l in log.readAsLinesSync())
        jsonDecode(l) as Map<String, Object?>,
    ].where((l) => l['type'] == 'decision').toList();
    expect({for (final d in decisions) d['model']}, {_qwen.id, _gemma.id});
    expect([for (final d in decisions) d['fallback']], everyElement(isFalse));

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MatchSetup), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(device.isAwake, isFalse);
    expect((await games.load())!.seed, 5);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Watch a match marks the models without reasons', (tester) async {
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final small = modelCatalog.firstWhere((m) => m.id == 'qwen3.5-0.8b');
    await tester.pumpWidget(
      GinApp(
        models: ScriptedModelStore(installed: {_gemma.id, small.id}),
        games: MemoryGameStore(),
        device: device,
        seed: 3,
        settings: Settings(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch a match'));
    await tester.pumpAndSettle();
    // One per seat.
    expect(find.text('~530 MB · No reasons'), findsNWidgets(2));
    expect(find.text('~3100 MB'), findsNWidgets(2));
    expect(find.text('~3100 MB · No reasons'), findsNothing);
  });

  testWidgets('a watched match logs its end', (tester) async {
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      GinApp(
        models: ScriptedModelStore(installed: {_qwen.id}),
        games: MemoryGameStore(),
        device: device,
        seed: 3,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch a match'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Start'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final c = tester
        .widget<SpectatorScreen>(find.byType(SpectatorScreen))
        .controller;
    c.setSpeed(4);
    for (var i = 0; i < 20000 && c.state.phase != Phase.gameOver; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(c.state.phase, Phase.gameOver);

    final log = File('${device.dir.path}/decisions.jsonl');
    final line = [
      for (final l in log.readAsLinesSync())
        jsonDecode(l) as Map<String, Object?>,
    ].singleWhere((l) => l['type'] == 'game');
    expect(line['game_id'], '3');
    expect(line['players'], [_qwen.id, 'Greedy bot']);
    expect(line['player_types'], ['local_llm', 'bot']);
    expect(line['winner'], c.state.lastHand!.winner);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });
}
