import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/pacing.dart';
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
import 'package:gin_app/src/ui/replay_hand.dart';
import 'package:gin_app/src/ui/replay_panel.dart';
import 'package:gin_app/src/ui/spectator_screen.dart';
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
import 'support/positions.dart';

/// A tile or section header of the seat pickers whose label starts with
/// [label] (`Seat 1: Greedy bot`, `Seat 2: Models`).
Finder _seatChoice(String label) =>
    find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}(, |\$)'));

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

/// Plays its first legal move once [gate] completes.
class _Gated implements Player {
  final gate = Completer<void>();

  @override
  String get name => 'gated';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    await gate.future;
    return Decision(legal.first);
  }
}

/// A JSON reply naming the first choice, with [reason].
String _valid(LlmRequest r, String reason) =>
    jsonEncode({'reason': reason, 'action': r.choices.first});

/// A match of [seats]. [_showFlow] disposes it; for [_show], wrap it in
/// [_owned].
GameController _game(
  List<SeatInfo> seats, {
  int seed = 1,
  List<String> replay = const [],
  Pacing pacing = const InstantPacing(),
}) => GameController(
  seats: seats,
  seed: seed,
  store: MemoryGameStore(),
  replay: replay,
  pacing: pacing,
);

/// [c], disposed after the test.
GameController _owned(GameController c) {
  addTearDown(c.dispose);
  return c;
}

/// Qwen against Gemma, both LLM players over [store]'s clients; disposed after
/// the test.
Future<GameController> _match(
  ScriptedModelStore store, {
  Pacing pacing = const InstantPacing(),
}) async {
  const seed = 1;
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
  return _owned(_game(seats, seed: seed, pacing: pacing));
}

Future<void> _show(WidgetTester tester, GameController c) => _showHome(
  tester,
  SpectatorScreen(controller: c, catalog: builtInCatalog()),
);

/// The screen inside its [GameFlow], as the app shows it: hand results come
/// up, and unmounting disposes [c].
Future<void> _showFlow(WidgetTester tester, GameController c) => _showHome(
  tester,
  GameFlow(
    controller: c,
    handResult: (onNext, onHome) => HandResultScreen(
      controller: c,
      catalog: builtInCatalog(),
      onNext: onNext,
      onHome: onHome,
    ),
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

final _step = find.bySemanticsLabel('Step one move');

Future<void> _tapStep(WidgetTester tester) async {
  await tester.tap(_step);
  await tester.pump();
}

/// Ends [n] of the waits between moves, one after the other.
Future<void> _pass(WidgetTester tester, SteppedPacing pacing, int n) async {
  for (var i = 0; i < n; i++) {
    pacing.next();
    await tester.pump();
  }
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
  });

  testWidgets('the panel shows the latest move and its reason only', (
    tester,
  ) async {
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
    final mover = c.steps.last.seat!;
    final latest = c.lastDecision[mover]!;
    final other = c.lastDecision[1 - mover]!;
    final panel = find.byType(ReplayPanel);
    expect(
      find.descendant(of: panel, matching: find.text('“${latest.reason}”')),
      findsOneWidget,
    );
    expect(find.textContaining(other.reason!), findsNothing);
    // The next move replaces it.
    await _tapStep(tester);
    expect(find.textContaining(latest.reason!), findsNothing);
    final next = c.steps.last.decision!;
    expect(find.text('“${next.reason}”'), findsOneWidget);
  });

  testWidgets("the panel's move names only the latest mover", (tester) async {
    final c = await _match(ScriptedModelStore());
    c.pause();
    await _show(tester, c);
    final first = c.state.turn;
    final names = ['Qwen3.5 0.8B', 'Gemma 4 E2B'];
    await _tapStep(tester);
    final action = describeAction(c.lastDecision[first]!.action);
    expect(find.textContaining('${names[first]}: $action'), findsOneWidget);
    while (c.steps.last.seat == first) {
      await _tapStep(tester);
    }
    expect(find.textContaining('${names[first]}: '), findsNothing);
    expect(find.textContaining('${names[1 - first]}: '), findsOneWidget);
  });

  testWidgets('a model that gives no reasons shows its move and time', (
    tester,
  ) async {
    final c = _owned(
      _game([
        SeatInfo(name: _qwen.id, kind: 'llm', player: _Unreasoned()),
        SeatInfo(name: _gemma.id, kind: 'llm', player: _Unreasoned()),
      ]),
    )..pause();
    await _show(tester, c);
    final mover = c.state.turn;
    await _tapStep(tester);
    final d = c.lastDecision[mover]!;
    expect(d.reason, isNull);
    expect(find.text('No reason given'), findsNothing);
    final move = find.textContaining('${describeAction(d.action)} · 0.6 s');
    expect(move, findsOneWidget);
    final panel = find.ancestor(of: move, matching: find.byType(ReplayPanel));
    // The piles' captions and the move, and no line for a reason.
    expect(
      tester
          .widgetList<Text>(
            find.descendant(of: panel, matching: find.byType(Text)),
          )
          .map((t) => t.data),
      [
        'Stock · ${c.state.stock.length}',
        'Discard',
        tester.widget<Text>(move).data,
      ],
    );
  });

  testWidgets('the latest move keeps its draw source', (tester) async {
    // Seat 0 takes every discard, seat 1 draws from the stock.
    final c = _owned(
      _game([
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
      ]),
    )..pause();
    await _show(tester, c);
    bool seatDiscarded(int seat) =>
        c.steps.last.seat == seat && c.steps.last.action is Discard;
    bool tookAndDiscarded() {
      final h = c.state.history;
      return seatDiscarded(0) && h[h.length - 2].action is TakeDiscard;
    }

    while (!tookAndDiscarded()) {
      await _tapStep(tester);
    }
    final h = c.state.history;
    final took = (h[h.length - 2].action as TakeDiscard).card;
    final first = (h.last.action as Discard).card;
    final tookMove =
        'Greedy bot: Took $took from the discard. '
        'Discarded $first.';
    expect(find.textContaining(tookMove), findsOneWidget);

    while (!seatDiscarded(1)) {
      await _tapStep(tester);
    }
    final second = (c.state.history.last.action as Discard).card;
    expect(
      find.textContaining(
        'Greedy bot: Drew from the stock. Discarded $second.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining(tookMove), findsNothing);
  });

  testWidgets('the card just drawn is New in its hand until the discard', (
    tester,
  ) async {
    // Seat 0 takes every discard, seat 1 draws from the stock.
    final c = _owned(
      _game([
        for (final takes in [true, false])
          SeatInfo(
            name: 'Greedy bot',
            kind: 'bot',
            player: _DrawingBot(takes: takes),
          ),
      ]),
    )..pause();
    await _show(tester, c);
    final tag = find.text('New');
    expect(tag, findsNothing);
    for (final seat in [0, 1]) {
      bool drew() =>
          c.steps.last.seat == seat && c.state.hands[seat].length == 11;
      while (!drew()) {
        await _tapStep(tester);
      }
      final before = c.steps.last.before!.hands[seat];
      final drawn = c.state.hands[seat].singleWhere((k) => !before.contains(k));
      expect(tag, findsOneWidget);
      // Seat 0's hand is above seat 1's.
      final marked = find.descendant(
        of: find.byType(ReplayHandView).at(seat),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Semantics &&
              w.properties.label == '$drawn' &&
              w.properties.value == 'New',
        ),
      );
      expect(find.descendant(of: marked, matching: tag), findsOneWidget);

      await _tapStep(tester);
      expect(c.steps.last.action, isA<Discard>());
      expect(tag, findsNothing);
    }
  });

  testWidgets('pause and step', (tester) async {
    final pacing = SteppedPacing();
    final c = await _match(ScriptedModelStore(), pacing: pacing);
    await _show(tester, c);
    await _pass(tester, pacing, 3);
    expect(c.decisions, hasLength(4));

    await tester.tap(find.bySemanticsLabel('Pause'));
    await tester.pump();
    expect(c.paused, isTrue);
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    final n = c.decisions.length;
    // The wait already running ends without a move.
    await _pass(tester, pacing, 1);
    expect(c.decisions, hasLength(n));
    expect(pacing.waits, isEmpty);

    await _tapStep(tester);
    expect(c.decisions, hasLength(n + 1));
    expect(c.paused, isTrue);
    expect(pacing.waits, isEmpty);

    await tester.tap(find.bySemanticsLabel('Play'));
    await tester.pump();
    await _pass(tester, pacing, 2);
    expect(c.paused, isFalse);
    expect(c.decisions, hasLength(n + 3));
  });

  testWidgets('speed buttons change the delay', (tester) async {
    final pacing = SteppedPacing();
    final c = await _match(ScriptedModelStore(), pacing: pacing);
    await _show(tester, c);
    expect(pacing.waits, [const Duration(milliseconds: 600)]);
    for (final (label, speed, ms) in [
      ('4×', 4, 150),
      ('2×', 2, 300),
      ('1×', 1, 600),
    ]) {
      await tester.tap(find.text(label));
      await tester.pump();
      expect(c.speed, speed);
      await _pass(tester, pacing, 1);
      expect(pacing.waits, [Duration(milliseconds: ms)]);
    }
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
  });

  testWidgets('leaving the screen pauses', (tester) async {
    final pacing = SteppedPacing();
    final c = await _match(ScriptedModelStore(), pacing: pacing);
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
    await tester.pump(const Duration(seconds: 1));
    await _pass(tester, pacing, 2);
    expect(c.decisions, hasLength(3));
    expect(c.paused, isFalse);

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SpectatorScreen), findsNothing);
    expect(c.paused, isTrue);
    final n = c.decisions.length;
    await _pass(tester, pacing, 1);
    expect(pacing.waits, isEmpty);
    expect(c.decisions, hasLength(n));
  });

  testWidgets('sending the app to the background pauses', (tester) async {
    final pacing = SteppedPacing();
    final c = await _match(ScriptedModelStore(), pacing: pacing);
    await _show(tester, c);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(c.paused, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(c.paused, isTrue, reason: 'the viewer resumes it by hand');
  });

  group('hand result', () {
    /// Two Greedy bots, [before] moves before the end of their first hand.
    GameController bots(int before, {Pacing pacing = const InstantPacing()}) {
      final at = greedyFirstHand.back(before);
      return _game(
        [
          SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
          SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
        ],
        seed: at.seed,
        replay: at.actions,
        pacing: pacing,
      );
    }

    testWidgets('continues after 3 s', (tester) async {
      // The bots wait, so that hand 2 is still on when the result is gone.
      final pacing = SteppedPacing();
      final c = bots(3, pacing: pacing);
      await _showFlow(tester, c);
      expect(c.lastHandResult, isNull);
      await _pass(tester, pacing, 2);
      expect(c.state.phase, Phase.handOver);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(HandResultScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(HandResultScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(HandResultScreen), findsNothing);
      expect(c.state.handNo, 2);
    });

    testWidgets('waits for Next hand while paused', (tester) async {
      final c = bots(1)..pause();
      await _showFlow(tester, c);
      await _tapStep(tester);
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
    });

    testWidgets("the hand's last move keeps its draw, then the deal shows", (
      tester,
    ) async {
      // Each seat's last turn: a draw, then a discard or the knock.
      final c = bots(4)..pause();
      await _showFlow(tester, c);
      for (var i = 0; i < 2; i++) {
        await _tapStep(tester);
      }
      expect(
        find.textContaining('Greedy bot: Drew from the stock. Discarded J♣.'),
        findsOneWidget,
      );
      for (var i = 0; i < 2; i++) {
        await _tapStep(tester);
      }
      expect(c.state.phase, Phase.handOver);
      expect(
        find.textContaining(
          'Greedy bot: Drew from the stock. Knocked, discarding 6♠.',
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Next hand'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(HandResultScreen), findsNothing);
      expect(c.state.handNo, 2);
      expect(c.state.history, isEmpty);
      expect(find.text('Hand 2 is dealt.'), findsOneWidget);
      expect(find.textContaining('Knocked'), findsNothing);

      // The new hand's first move, a pass or the upcard, has no draw before it.
      final mover = c.state.turn;
      await _tapStep(tester);
      final first = describeAction(c.lastDecision[mover]!.action);
      expect(find.textContaining('Greedy bot: $first'), findsOneWidget);
      expect(find.textContaining('Drew from the stock. $first'), findsNothing);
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
    final model = SeatInfo(
      name: _qwen.id,
      kind: 'llm',
      player: LlmPlayer(
        client: await store.open(_qwen),
        mode: AnswerMode.jsonReason,
        gameSeed: greedyFirstHand.seed,
      ),
    );
    final bot = SeatInfo(
      name: 'Greedy bot',
      kind: 'bot',
      player: GreedyPlayer(),
    );
    // The model has the last turn but one, the bot ends the hand.
    final at = greedyFirstHand.back(4);
    final c = _game(
      at.state.turn == 0 ? [model, bot] : [bot, model],
      seed: at.seed,
      replay: at.actions,
    )..pause();
    await _showFlow(tester, c);
    for (var i = 0; i < 4; i++) {
      await _tapStep(tester);
    }
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(HandResultScreen), findsOneWidget);
    expect(find.text('How Qwen3.5 0.8B played the hand'), findsOneWidget);
    expect(find.textContaining('“Qwen says 0”'), findsOneWidget);
    expect(find.textContaining('played the hand'), findsOneWidget);
  });

  testWidgets('seat 1 has the amber accent, seat 2 the teal one', (
    tester,
  ) async {
    final c = await _match(ScriptedModelStore());
    c.pause();
    await _show(tester, c);
    final hands = tester
        .widgetList<ReplayHandView>(find.byType(ReplayHandView))
        .toList();
    expect(hands, hasLength(2));
    expect(hands[0].accent, AppColors.amber);
    expect(hands[1].accent, AppColors.teal);
    expect([for (final h in hands) h.name], ['Qwen3.5 0.8B', 'Gemma 4 E2B']);
    // The score takes the seat's colour, as in the mockup.
    for (final (i, h) in hands.indexed) {
      final score = tester.widget<Text>(
        find.descendant(
          of: find.byWidget(h),
          matching: find.text('Score ${h.score}'),
        ),
      );
      expect(score.style!.color, i == 0 ? AppColors.amber : AppColors.teal);
    }
  });

  testWidgets('the table fits a phone without scrolling', (tester) async {
    final c = await _match(ScriptedModelStore());
    c.pause();
    await _show(tester, c);
    await _tapStep(tester);
    for (final hand in find.byType(ReplayHandView).evaluate()) {
      expect(
        find.ancestor(
          of: find.byWidget(hand.widget),
          matching: find.byType(Scrollable),
        ),
        findsNothing,
      );
    }
    expect(find.byType(ReplayPanel), findsOneWidget);
    expect(find.textContaining('s/move · illegal'), findsOneWidget);
    // No seat has its own s/move any more.
    expect(find.textContaining(' s/move'), findsNothing);
  });

  testWidgets("the deciding seat's line shows how long it thinks", (
    tester,
  ) async {
    final pacing = SteppedPacing();
    final gated = _Gated();
    final c = _owned(
      _game([
        SeatInfo(name: _qwen.id, kind: 'llm', player: gated),
        SeatInfo(name: _gemma.id, kind: 'llm', player: gated),
      ], pacing: pacing),
    );
    await _show(tester, c);
    for (var i = 0; i < 12; i++) {
      pacing.tick();
    }
    await tester.pump();
    final thinking = find.text('1.2s');
    expect(thinking, findsOneWidget);
    expect(find.bySemanticsLabel('Thinking 1.2s'), findsOneWidget);
    final seat = c.thinkingSeat!;
    expect(
      find.ancestor(
        of: thinking,
        matching: find.byWidget(
          tester
              .widgetList<ReplayHandView>(find.byType(ReplayHandView))
              .elementAt(seat),
        ),
      ),
      findsOneWidget,
    );
    gated.gate.complete();
    await tester.pump();
    await tester.pump();
    expect(thinking, findsNothing);
  });

  testWidgets("a thinking seat's line fits a narrow phone with large text", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ReplayHandView(
                name: 'Qwen3.5 0.8B',
                isAi: true,
                score: 100,
                cards: const [],
                cardWidth: 40,
                thinking: const Duration(milliseconds: 123400),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('123.4s'), findsOneWidget);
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
        await tester.ensureVisible(_seatChoice(t));
        await tester.pump();
        await tester.tap(_seatChoice(t));
        await tester.pump();
      }
      if (find.bySemanticsLabel('Start').evaluate().isNotEmpty) {
        await tester.tap(find.bySemanticsLabel('Start'));
        await tester.pump();
      }
      return started;
    }

    testWidgets('each seat starts with Bots open and Models closed', (
      tester,
    ) async {
      await pick(tester, {_qwen.id, _gemma.id});
      for (final seat in [1, 2]) {
        expect(
          tester.getSemantics(_seatChoice('Seat $seat: Bots')),
          isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
        );
        expect(
          tester.getSemantics(_seatChoice('Seat $seat: Models')),
          isSemantics(
            isButton: true,
            hasExpandedState: true,
            isExpanded: false,
          ),
        );
        expect(
          find.bySemanticsLabel(
            'Seat $seat: Neural bot, Hard, A small neural network that '
            'learned from 500,000 Teacher moves. Close to the Teacher, but '
            'answers at once.',
          ),
          findsOneWidget,
        );
        expect(_seatChoice('Seat $seat: Qwen3.5 0.8B'), findsNothing);
      }
      expect(find.text('Selected: Gemma 4 E2B'), findsOneWidget);
      expect(find.text('Selected: Qwen3.5 0.8B'), findsOneWidget);
      expect(find.text('Gemma 4 E2B, Qwen3.5 0.8B'), findsNothing);
      expect(find.text('Hard'), findsNWidgets(2));
    });

    testWidgets("tapping a seat's header shows or hides that seat's tiles", (
      tester,
    ) async {
      await pick(tester, {_qwen.id, _gemma.id}, taps: ['Seat 1: Models']);
      expect(_seatChoice('Seat 1: Qwen3.5 0.8B'), findsOneWidget);
      expect(_seatChoice('Seat 2: Qwen3.5 0.8B'), findsNothing);
      expect(find.text('Selected: Gemma 4 E2B'), findsNothing);
      expect(find.text('Selected: Qwen3.5 0.8B'), findsOneWidget);
      expect(
        tester.getSemantics(_seatChoice('Seat 1: Models')),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );

      await tester.ensureVisible(_seatChoice('Seat 1: Bots'));
      await tester.pump();
      await tester.tap(_seatChoice('Seat 1: Bots'));
      await tester.pump();
      expect(_seatChoice('Seat 1: Greedy bot'), findsNothing);
      expect(_seatChoice('Seat 2: Greedy bot'), findsOneWidget);
      expect(
        find.text('Greedy bot, Careful bot, Neural bot, Teacher bot'),
        findsOneWidget,
      );
    });

    testWidgets("a closed section shows the seat's default pick in its accent "
        'colour and its label', (tester) async {
      await pick(tester, {_qwen.id, _gemma.id});
      for (final (seat, name, accent) in [
        (1, 'Gemma 4 E2B', AppColors.amber),
        (2, 'Qwen3.5 0.8B', AppColors.teal),
      ]) {
        final shown = tester.widget<Text>(find.text('Selected: $name'));
        expect(shown.style!.color, accent);
        expect(
          find.bySemanticsLabel('Seat $seat: Models, 2, Selected: $name'),
          findsOneWidget,
        );
        // The header says it already.
        expect(find.bySemanticsLabel('Selected: $name'), findsNothing);
      }
    });

    testWidgets('a closed Models section shows the picked model', (
      tester,
    ) async {
      await pick(
        tester,
        {_qwen.id, _gemma.id},
        taps: ['Seat 1: Models', 'Seat 1: Qwen3.5 0.8B', 'Seat 1: Models'],
      );
      expect(
        find.bySemanticsLabel('Seat 1: Models, 2, Selected: Qwen3.5 0.8B'),
        findsOneWidget,
      );
      // Seat 1's pick and seat 2's default.
      expect(find.text('Selected: Qwen3.5 0.8B'), findsNWidgets(2));
    });

    testWidgets('after picking a bot, closed Models shows its names and '
        'closed Bots the bot', (tester) async {
      await pick(
        tester,
        {_qwen.id, _gemma.id},
        taps: ['Seat 1: Careful bot', 'Seat 1: Bots'],
      );
      expect(find.text('Gemma 4 E2B, Qwen3.5 0.8B'), findsOneWidget);
      expect(find.bySemanticsLabel('Seat 1: Models, 2'), findsOneWidget);
      expect(find.text('Selected: Careful bot'), findsOneWidget);
      expect(
        find.bySemanticsLabel(
          'Seat 1: Bots, ${builtInBots.length}, Selected: Careful bot',
        ),
        findsOneWidget,
      );
    });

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
          taps: [
            'Seat 1: Models',
            'Seat 1: Qwen3.5 0.8B',
            'Seat 2: Models',
            'Seat 2: Gemma 4 E2B',
          ],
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
          taps: ['Seat 2: Models', 'Seat 2: ${added.label}'],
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
            taps: [
              'Seat 1: ${bot.label}',
              'Seat 2: Models',
              'Seat 2: Qwen3.5 0.8B',
            ],
          ),
          (bot, _qwen),
        );
        expect(find.text(bot.description), findsNWidgets(2));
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
      GinApp(
        session: fakeSession(
          models: models,
          device: device,
          seed: 3,
          pacing: SteppedPacing(),
        ),
      ),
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
  });

  testWidgets('Watch a match plays it awake and keeps the saved game', (
    tester,
  ) async {
    final pacing = SteppedPacing();
    final models = ScriptedModelStore(installed: {_qwen.id, _gemma.id});
    final games = MemoryGameStore();
    final log = MemoryDecisionLog();
    await games.save(
      SavedGame(seed: 5, players: ['human', 'greedy'], actions: const []),
    );
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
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
          seed: 3,
          pacing: pacing,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Watch a match'));
    await tester.pumpAndSettle();
    expect(find.byType(MatchSetup), findsOneWidget);
    for (final label in [
      'Seat 1: Models',
      'Seat 1: Qwen3.5 0.8B',
      'Seat 2: Models',
      'Seat 2: Gemma 4 E2B',
    ]) {
      await tester.ensureVisible(_seatChoice(label));
      await tester.pump();
      await tester.tap(_seatChoice(label));
      await tester.pump();
    }
    await tester.tap(find.bySemanticsLabel('Start'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SpectatorScreen), findsOneWidget);
    expect(models.opened, containsAll([_qwen.id, _gemma.id]));
    expect(device.isAwake, isTrue);
    await _pass(tester, pacing, 4);

    final decisions = log.ofType('decision');
    expect({for (final d in decisions) d['model']}, {_qwen.id, _gemma.id});
    expect([for (final d in decisions) d['fallback']], everyElement(isFalse));

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(MatchSetup), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(device.isAwake, isFalse);
    expect((await games.load())!.seed, 5);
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
        session: fakeSession(
          models: ScriptedModelStore(installed: {_gemma.id, small.id}),
          device: device,
          seed: 3,
          settings: Settings(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Watch a match'));
    await tester.pumpAndSettle();
    for (final header in ['Seat 1: Models', 'Seat 2: Models']) {
      await tester.ensureVisible(_seatChoice(header));
      await tester.pump();
      await tester.tap(_seatChoice(header));
      await tester.pump();
    }
    // One per seat.
    expect(find.text('~530 MB · No reasons'), findsNWidgets(2));
    expect(find.text('~3100 MB'), findsNWidgets(2));
    expect(find.text('~3100 MB · No reasons'), findsNothing);
  });
}
