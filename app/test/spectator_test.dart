import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/main.dart';
import 'package:gin_app/src/game/action_text.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/pacing.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_app/src/models/opponent.dart';
import 'package:gin_app/src/models/opponent_roster.dart';
import 'package:gin_app/src/settings.dart';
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
import 'support/phone_view.dart';
import 'support/positions.dart';
import 'support/replay_table_fits.dart';
import 'support/scripted_players.dart';
import 'support/seats.dart';

/// A tile or section header of the seat pickers whose label starts with
/// [label] (`Seat 1: Neural bot`, `Seat 2: Models`).
Finder _seatChoice(String label) =>
    find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}(, |\$)'));

final _terse = testModels.firstWhere((m) => m.id == 'terse-0.8b');
final _chatty = testModels.firstWhere((m) => m.id == 'chatty-2b');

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

/// Decides as [player] does; its moves take the [times] in ms, one after the
/// other and then from the first again. A null leaves the move untimed.
class _Timed implements Player {
  _Timed(this.player, this.times);

  final Player player;
  final List<int?> times;
  int _moves = 0;

  @override
  String get name => 'timed';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final d = await player.decide(view, legal);
    final ms = times[_moves++ % times.length];
    return Decision(
      d.action,
      reason: d.reason,
      meta: {
        ...d.meta,
        if (ms != null) 'latency_ms': {'total': ms},
      },
    );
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

/// Terse against Chatty, both LLM players over [store]'s clients; disposed after
/// the test.
Future<GameController> _match(
  ScriptedModelStore store, {
  Pacing pacing = const InstantPacing(),
}) async {
  const seed = 1;
  final seats = <SeatInfo>[];
  for (final m in [_terse, _chatty]) {
    final client = await store.open(
      m,
      alongside: {for (final s in seats) s.participant.id},
    );
    seats.add(
      seatOf(
        m.id,
        LlmPlayer(client: client, mode: AnswerMode.jsonReason, gameSeed: seed),
      ),
    );
  }
  return _owned(_game(seats, seed: seed, pacing: pacing));
}

Future<void> _show(WidgetTester tester, GameController c) =>
    _showHome(tester, SpectatorScreen(controller: c));

/// The screen inside its [GameFlow], as the app shows it: hand results come
/// up, and unmounting disposes [c].
Future<void> _showFlow(WidgetTester tester, GameController c) => _showHome(
  tester,
  GameFlow(
    controller: c,
    handResult: (onNext, onHome) =>
        HandResultScreen(controller: c, onNext: onNext, onHome: onHome),
    autoContinue: const Duration(seconds: 3),
    screen: SpectatorScreen(controller: c),
  ),
);

Future<void> _showHome(WidgetTester tester, Widget home) async {
  setPhoneView(tester);
  await pumpThemed(tester, home);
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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(NetAsset.neuralBot.load);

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
    expect(find.text('Terse 0.8B'), findsOneWidget);
    expect(find.text('Chatty 2B'), findsOneWidget);
  });

  testWidgets('the panel shows the latest move and its reason only', (
    tester,
  ) async {
    final store = ScriptedModelStore(
      clients: {
        _terse.id: ScriptedAppLlmClient(
          _terse.id,
          (r, n) => _valid(r, 'Terse likes runs $n'),
        ),
        _chatty.id: ScriptedAppLlmClient(
          _chatty.id,
          (r, n) => _valid(r, 'Chatty keeps low cards $n'),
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
    final names = ['Terse 0.8B', 'Chatty 2B'];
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
        seatOf(_terse.id, _Unreasoned()),
        seatOf(_chatty.id, _Unreasoned()),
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
        neuralSeat(ScriptedPlayer.takingDiscards()),
        neuralSeat(ScriptedPlayer()),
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
        'Neural bot: Took $took from the discard. '
        'Discarded $first.';
    expect(find.textContaining(tookMove), findsOneWidget);

    while (!seatDiscarded(1)) {
      await _tapStep(tester);
    }
    final second = (c.state.history.last.action as Discard).card;
    expect(
      find.textContaining(
        'Neural bot: Drew from the stock. Discarded $second.',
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
          neuralSeat(
            takes ? ScriptedPlayer.takingDiscards() : ScriptedPlayer(),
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
    // Chatty: an unreadable reply then a good one (illegal, no fallback), then
    // two unreadable replies (illegal, fallback), then good ones.
    final chatty = ScriptedAppLlmClient(
      _chatty.id,
      (r, n) => switch (n) {
        0 || 2 || 3 => 'no idea',
        _ => _valid(r, 'Chatty $n'),
      },
    );
    final store = ScriptedModelStore(
      clients: {
        _terse.id: ScriptedAppLlmClient(_terse.id, (r, n) => _valid(r, 'Q $n')),
        _chatty.id: chatty,
      },
    );
    final c = await _match(store);
    c.pause();
    await _show(tester, c);
    expect(find.text('Move 0 · illegal 0 / 0 fallback'), findsOneWidget);
    for (var i = 0; i < 20 && chatty.requests < 4; i++) {
      await _tapStep(tester);
    }
    expect(chatty.requests, 4);
    final moves = c.decisions.length;
    expect(find.textContaining('Move $moves · '), findsOneWidget);
    expect(find.textContaining('illegal 2 / 1 fallback'), findsOneWidget);
  });

  testWidgets("timed bots show the latest move's time and one average over "
      'the timed moves of both seats', (tester) async {
    final c = _owned(
      _game([
        // Its second move is untimed, as a forced one is.
        seatOf('mega', _Timed(ScriptedPlayer(), [5800, null])),
        seatOf('neural-search', _Timed(ScriptedPlayer(), [1000])),
      ]),
    )..pause();
    await _show(tester, c);
    final times = <double>[];
    final seen = <double?>{};
    for (var i = 0; i < 6; i++) {
      await _tapStep(tester);
      final d = c.steps.last.decision!;
      final seconds = DecisionOutcome.of(d).seconds;
      seen.add(seconds);
      if (seconds != null) times.add(seconds);
      final move = describeAction(d.action);
      expect(
        find.textContaining(
          RegExp(
            '${RegExp.escape(move)}'
            '${seconds == null ? '' : ' · $seconds s'}\$',
          ),
        ),
        findsOneWidget,
      );
      final mean = times.reduce((a, b) => a + b) / times.length;
      expect(
        find.text(
          'Move ${i + 1} · ${mean.toStringAsFixed(1)}s/move · '
          'illegal 0 / 0 fallback',
        ),
        findsOneWidget,
      );
    }
    expect(seen, {5.8, null, 1.0});
  });

  testWidgets('without a timed move there is no time per move', (tester) async {
    final c = _owned(_game([neuralSeat(), neuralSeat()]))..pause();
    await _show(tester, c);
    await _tapStep(tester);
    expect(find.text('Move 1 · illegal 0 / 0 fallback'), findsOneWidget);
    expect(find.textContaining('s/move'), findsNothing);
  });

  testWidgets('leaving the screen pauses', (tester) async {
    final pacing = SteppedPacing();
    final c = await _match(ScriptedModelStore(), pacing: pacing);
    setPhoneView(tester);
    await pumpThemed(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SpectatorScreen(controller: c),
            ),
          ),
          child: const Text('Watch'),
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
    /// Two Neural bots, [before] moves before the end of their first hand.
    GameController bots(int before, {Pacing pacing = const InstantPacing()}) {
      final at = greedyFirstHand.back(before);
      return _game(
        [neuralSeat(), neuralSeat()],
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
        find.textContaining('Neural bot: Drew from the stock. Discarded J♣.'),
        findsOneWidget,
      );
      for (var i = 0; i < 2; i++) {
        await _tapStep(tester);
      }
      expect(c.state.phase, Phase.handOver);
      expect(
        find.textContaining(
          'Neural bot: Drew from the stock. Knocked, discarding 6♠.',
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
      expect(find.textContaining('Neural bot: $first'), findsOneWidget);
      expect(find.textContaining('Drew from the stock. $first'), findsNothing);
    });
  });

  testWidgets("a model against a bot: the hand result shows the model's "
      'reasons', (tester) async {
    final store = ScriptedModelStore(
      clients: {
        _terse.id: ScriptedAppLlmClient(
          _terse.id,
          (r, n) => _valid(r, 'Terse says $n'),
        ),
      },
    );
    final model = seatOf(
      _terse.id,
      LlmPlayer(
        client: await store.open(_terse),
        mode: AnswerMode.jsonReason,
        gameSeed: greedyFirstHand.seed,
      ),
    );
    final bot = neuralSeat();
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
    expect(find.text('How Terse 0.8B played the hand'), findsOneWidget);
    expect(find.textContaining('“Terse says 0”'), findsOneWidget);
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
    expect([for (final h in hands) h.name], ['Terse 0.8B', 'Chatty 2B']);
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
    final gated = GatedPlayer(
      ScriptedPlayer(plays: const [TakeUpcard, DrawStock, Discard]),
      gate: Completer(),
    );
    final c = _owned(
      _game([
        seatOf(_terse.id, gated),
        seatOf(_chatty.id, gated),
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
    gated.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(thinking, findsNothing);
  });

  testWidgets("a thinking seat's line fits a narrow phone with large text", (
    tester,
  ) async {
    setPhoneView(tester, size: const Size(320, 640));
    await pumpThemed(
      tester,
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(2)),
        child: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ReplayHandView(
              name: 'Terse 0.8B',
              isAi: true,
              score: 100,
              cards: const [],
              cardWidth: 40,
              thinking: const Duration(milliseconds: 123400),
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
      List<ModelInfo> added = const [],
      List<ModelInfo> local = const [],
    }) async {
      final device = FakeDeviceServices();
      addTearDown(device.dispose);
      final catalog = ModelCatalog(
        file: MemoryAddedModelsFile(),
        local: MemoryLocalModels(local),
        builtIn: testModels,
      );
      await tester.runAsync(catalog.load);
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
      setPhoneView(tester);
      await pumpThemed(
        tester,
        MatchSetup(
          roster: OpponentRoster(
            downloads: downloads,
            catalog: catalog,
            mode: () => AnswerMode.jsonReason,
          ),
          onStart: (a, b) => started = (a, b),
        ),
      );
      await tester.pump();
      for (final t in taps) {
        await tester.ensureVisible(_seatChoice(t));
        await tester.pump();
        await tester.tap(_seatChoice(t));
        await tester.pump();
      }
      await tester.tap(find.bySemanticsLabel('Start'));
      await tester.pump();
      return started;
    }

    testWidgets("a seat's tile reads the seat, the name and the description", (
      tester,
    ) async {
      await pick(tester, {_terse.id, _chatty.id});
      for (final seat in [1, 2]) {
        expect(
          find.bySemanticsLabel(
            'Seat $seat: Neural bot, A small neural network that '
            'got better by playing against itself. It answers at once.',
          ),
          findsOneWidget,
        );
      }
    });

    testWidgets("tapping a seat's header leaves the other seat's sections, also "
        'after scrolling', (tester) async {
      await pick(tester, {_terse.id, _chatty.id}, taps: ['Seat 1: Models']);
      expect(_seatChoice('Seat 1: Terse 0.8B'), findsOneWidget);
      expect(_seatChoice('Seat 2: Terse 0.8B'), findsNothing);
      expect(find.text('Selected: Chatty 2B'), findsNothing);
      expect(find.text('Selected: Terse 0.8B'), findsOneWidget);
      expect(
        tester.getSemantics(_seatChoice('Seat 1: Models')),
        isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
      );

      await tester.ensureVisible(_seatChoice('Seat 1: Bots'));
      await tester.pump();
      await tester.tap(_seatChoice('Seat 1: Bots'));
      await tester.pump();
      expect(_seatChoice('Seat 1: Neural bot'), findsNothing);
      expect(_seatChoice('Seat 2: Neural bot'), findsOneWidget);
      expect(
        find.text(
          'Neural bot, Thinking Neural bot, big1024-r4',
        ),
        findsOneWidget,
      );

      await tester.ensureVisible(_seatChoice('Seat 2: Models'));
      await tester.pump();
      await tester.ensureVisible(_seatChoice('Seat 1: Models'));
      await tester.pump();
      expect(_seatChoice('Seat 1: Neural bot'), findsNothing);
      expect(_seatChoice('Seat 1: Terse 0.8B'), findsOneWidget);
    });

    testWidgets("a closed section shows the seat's default pick in its accent "
        'colour and its label', (tester) async {
      await pick(tester, {_terse.id, _chatty.id});
      for (final (seat, name, accent) in [
        (1, 'Chatty 2B', AppColors.amber),
        (2, 'Terse 0.8B', AppColors.teal),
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
        {_terse.id, _chatty.id},
        taps: ['Seat 1: Models', 'Seat 1: Terse 0.8B', 'Seat 1: Models'],
      );
      expect(
        find.bySemanticsLabel('Seat 1: Models, 2, Selected: Terse 0.8B'),
        findsOneWidget,
      );
      // Seat 1's pick and seat 2's default.
      expect(find.text('Selected: Terse 0.8B'), findsNWidgets(2));
    });

    testWidgets('starts the first installed model against the Neural bot', (
      tester,
    ) async {
      expect(await pick(tester, {_terse.id}), (_terse, neuralBot));
    });

    testWidgets('starts two picked models', (tester) async {
      expect(
        await pick(
          tester,
          {_terse.id, _chatty.id},
          taps: [
            'Seat 1: Models',
            'Seat 1: Terse 0.8B',
            'Seat 2: Models',
            'Seat 2: Chatty 2B',
          ],
        ),
        (_terse, _chatty),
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
          {_terse.id, added.id},
          added: [added],
          taps: ['Seat 2: Models', 'Seat 2: ${added.label}'],
        ),
        (_terse, added),
      );
    });

    testWidgets('each bot can be picked for either seat against a model', (
      tester,
    ) async {
      for (final bot in builtInBots) {
        expect(await pick(tester, {_terse.id}, taps: ['Seat 2: ${bot.label}']), (
          _terse,
          bot,
        ));
        await tester.pumpWidget(const SizedBox());
        expect(
          await pick(
            tester,
            {_terse.id},
            taps: [
              'Seat 1: ${bot.label}',
              'Seat 2: Models',
              'Seat 2: Terse 0.8B',
            ],
          ),
          (bot, _terse),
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
              {_terse.id},
              taps: ['Seat 1: ${first.label}', 'Seat 2: ${second.label}'],
            ),
            (first, second),
          );
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('without an installed model it offers the bots only, and '
        'starts the Neural bot against itself', (tester) async {
      expect(await pick(tester, {}), (neuralBot, neuralBot));
      for (final seat in [1, 2]) {
        expect(
          find.bySemanticsLabel('Seat $seat: Bots, 3'),
          findsOneWidget,
        );
        expect(_seatChoice('Seat $seat: Models'), findsNothing);
      }
      expect(find.text('MODELS'), findsNothing);
      expect(find.text('Download a model first'), findsNothing);
    });

    testWidgets('without a model any two bots start against each other', (
      tester,
    ) async {
      for (final first in builtInBots) {
        for (final second in builtInBots) {
          expect(
            await pick(
              tester,
              {},
              taps: ['Seat 1: ${first.label}', 'Seat 2: ${second.label}'],
            ),
            (first, second),
          );
          await tester.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('an installed local model can be picked', (tester) async {
      const local = ModelInfo(
        id: 'local:mine.gguf',
        label: 'mine',
        uri: '/models/mine.gguf',
        approxMb: 535,
      );
      expect(
        await pick(
          tester,
          {local.id},
          local: [local],
          taps: [
            'Seat 1: Neural bot',
            'Seat 2: Models',
            'Seat 2: ${local.label}',
          ],
        ),
        (neuralBot, local),
      );
    });
  });

  testWidgets('a new installation watches the Neural bot against itself', (
    tester,
  ) async {
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    setPhoneView(tester);
    final pacing = SteppedPacing();
    await tester.pumpWidget(
      GinApp(
        session: fakeSession(
          device: device,
          builtInModels: modelCatalog,
          seed: 3,
          pacing: pacing,
        ),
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
    expect(
      [for (final s in c.seats) s.participant.label],
      ['Neural bot', 'Neural bot'],
    );
    await _pass(tester, pacing, 4);
    expect(c.state.history, hasLength(5));
  });

  testWidgets('MatchSetup shows the loading model and disables Start', (
    tester,
  ) async {
    final models = _GatedModelStore(installed: {_terse.id});
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    setPhoneView(tester);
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
    expect(find.text('Loading Terse 0.8B…'), findsOneWidget);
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
    expect(find.text('Loading Terse 0.8B…'), findsNothing);
  });

  testWidgets('Watch a match plays it awake and keeps the saved game', (
    tester,
  ) async {
    final pacing = SteppedPacing();
    final models = ScriptedModelStore(installed: {_terse.id, _chatty.id});
    final games = MemoryGameStore();
    final log = MemoryDecisionLog();
    await games.save(
      SavedGame(seed: 5, players: ['human', 'neural'], actions: const []),
    );
    final device = FakeDeviceServices();
    addTearDown(device.dispose);
    setPhoneView(tester);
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
      'Seat 1: Terse 0.8B',
      'Seat 2: Models',
      'Seat 2: Chatty 2B',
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
    expect(models.opened, containsAll([_terse.id, _chatty.id]));
    expect(device.isAwake, isTrue);
    await _pass(tester, pacing, 4);

    final decisions = log.ofType('decision');
    expect({for (final d in decisions) d['model']}, {_terse.id, _chatty.id});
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
    setPhoneView(tester);
    final small = testModels.firstWhere((m) => m.id == 'terse-0.8b');
    await tester.pumpWidget(
      GinApp(
        session: fakeSession(
          models: ScriptedModelStore(installed: {_chatty.id, small.id}),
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

  group('in landscape', () {
    /// Terse draws from the stock and Chatty too, both with a reason and timed.
    GameController game({Pacing pacing = const InstantPacing()}) => _owned(
      _game([
        for (final m in [_terse, _chatty])
          seatOf(
            m.id,
            _Timed(
              ScriptedPlayer(
                reason: 'That discard does not fit my hand, so I draw.',
              ),
              [600],
            ),
          ),
      ], pacing: pacing),
    );

    for (final (:size, :insets, :textScale) in landscapeCases) {
      testWidgets('10 and 11 cards and all controls fit '
          '${size.width.round()}x${size.height.round()} at text scale '
          '$textScale', (tester) async {
        await loadAppFonts(tester);
        final c = game()..pause();
        setPhoneView(tester, size: size, insets: insets);
        await pumpThemed(
          tester,
          SpectatorScreen(controller: c),
          textScale: textScale,
        );
        await tester.pump();

        void expectFits() {
          final width = expectLandscapeTable(tester, c.state.hands);
          if (size == landscapePhone) expect(width, 62);
          final panel = find.byType(ReplayPanel);
          for (final label in [
            'Back',
            c.paused ? 'Play' : 'Pause',
            'Step one move',
            for (final s in [1, 2, 4]) 'Speed $s×',
          ]) {
            final f = find.bySemanticsLabel(label);
            expectOnScreen(tester, f, tappable: true);
            // They are in the top bar.
            expect(
              tester.getRect(f).bottom,
              lessThan(tester.getRect(panel).top),
            );
          }
          expectOnScreen(tester, find.text(c.paused ? 'PAUSED' : 'LIVE'));
          expectOnScreen(tester, find.textContaining('Match'));
          final counts = find.textContaining(
            c.decisions.isEmpty ? 'Move 0 · illegal ' : 's/move · illegal ',
          );
          expectOnScreen(tester, counts, within: panel);
          expect(
            tester.getRect(counts).bottom,
            greaterThan(tester.getRect(panel).bottom - 20),
          );
        }

        expect(c.state.hands.map((h) => h.length), [10, 10]);
        expectFits();
        for (var i = 0; i < 8 && c.steps.last.action is! DrawStock; i++) {
          await _tapStep(tester);
        }
        expect(c.state.hands.map((h) => h.length), containsAll([10, 11]));
        expect(find.text('New'), findsOneWidget);
        expectFits();
      });
    }

    testWidgets('turning the phone keeps the match running or paused', (
      tester,
    ) async {
      final pacing = SteppedPacing();
      final c = game(pacing: pacing);
      await _show(tester, c);
      await _pass(tester, pacing, 2);
      final steps = c.steps.length;

      setPhoneView(tester, size: landscapePhone, insets: landscapeInsets);
      await tester.pump();
      expectLandscapeTable(tester, c.state.hands);
      expect(c.paused, isFalse);
      expect(c.steps, hasLength(steps));
      await _pass(tester, pacing, 1);
      expect(c.steps, hasLength(steps + 1));

      await tester.tap(find.bySemanticsLabel('Pause'));
      await tester.pump();
      setPhoneView(tester);
      await tester.pump();
      expect(c.paused, isTrue);
      expect(find.text('PAUSED'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a small window and large text do not overflow', (
      tester,
    ) async {
      final c = game()..pause();
      for (final size in const [Size(568, 320), Size(480, 270)]) {
        for (final scale in [1.0, 3.0]) {
          setPhoneView(tester, size: size);
          await pumpThemed(
            tester,
            SpectatorScreen(controller: c),
            textScale: scale,
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$size $scale');
        }
      }
    });
  });
}
