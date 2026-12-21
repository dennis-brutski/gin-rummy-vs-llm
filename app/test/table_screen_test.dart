import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/game/pacing.dart';
import 'package:gin_app/src/models/background_teacher.dart';
import 'package:gin_app/src/models/hand_guess_net.dart';
import 'package:gin_app/src/models/teacher_values.dart';
import 'package:gin_app/src/ui/arranged_hand.dart';
import 'package:gin_app/src/ui/rules_screen.dart';
import 'package:gin_app/src/ui/seat_header.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'support/fake_pacing.dart';
import 'support/memory_added_models_file.dart';
import 'support/positions.dart';

import 'package:material_ui/material_ui.dart' hide Action, Card;

/// A bot that passes the upcard, draws from the stock and discards its first
/// legal card, with an optional [reason]; waits for [gate] when it is set.
class _ScriptedBot implements Player {
  _ScriptedBot({this.reason});

  final String? reason;
  Completer<void>? gate;

  @override
  String get name => 'scripted';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final g = gate;
    if (g != null) await g.future;
    final a = legal.firstWhere(
      (a) => a is PassUpcard || a is DrawStock,
      orElse: () => legal.whereType<Discard>().first,
    );
    return Decision(a, reason: reason);
  }
}

/// A bot that takes every discard, passes the upcard and discards its first
/// legal card.
class _TakingBot implements Player {
  @override
  String get name => 'scripted';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      Decision(
        legal.firstWhere(
          (a) => a is TakeDiscard || a is PassUpcard || a is Discard,
        ),
      );
}

/// A Teacher that answers each question with [valuesOf] and [bestOf] as
/// soon as it is asked, or, when [hold] is set, only once the test completes
/// the question's [Completer] in [held]. Logs every question and the deals it
/// was made with.
class _FakeTeacher {
  _FakeTeacher({this.hold = false});

  final bool hold;
  final made = <int>[];
  final asked = <({PlayerView view, List<Action> legal, int deals})>[];
  final held = <Completer<Decision>>[];

  /// The value of the [i]th legal action: −2.0, −0.5, +1.0, …
  static double valueOf(int i) => -2 + 1.5 * i;

  /// The Teacher's move: a knock when there is one, else the last action.
  static Action bestOf(List<Action> legal) =>
      legal.whereType<Knock>().firstOrNull ?? legal.last;

  static Decision answer(List<Action> legal) => Decision(
    bestOf(legal),
    meta: {
      'values': {for (final (i, a) in legal.indexed) a.id: valueOf(i)},
    },
  );

  /// The chip text of [a] for [legal].
  static String textOf(List<Action> legal, Action a) =>
      teacherValueText(valueOf(legal.indexWhere((l) => l.id == a.id)));

  Player call(int deals) {
    made.add(deals);
    return _FakeTeacherPlayer(this, deals);
  }
}

class _FakeTeacherPlayer implements Player {
  _FakeTeacherPlayer(this.fake, this.deals);

  final _FakeTeacher fake;
  final int deals;

  @override
  String get name => 'teacher';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) {
    fake.asked.add((view: view, legal: legal, deals: deals));
    if (!fake.hold) return Future.value(_FakeTeacher.answer(legal));
    final c = Completer<Decision>();
    fake.held.add(c);
    return c.future;
  }
}

/// You against [bot], who moves without waits; disposed after the test.
GameController _controller(
  Player bot, {
  int seed = 1,
  List<String> replay = const [],
  String name = 'Greedy bot',
  String kind = 'bot',
  Pacing pacing = const InstantPacing(),
}) {
  final c = GameController(
    seats: [
      SeatInfo(name: 'You', kind: 'human', player: HumanPlayer()),
      SeatInfo(name: name, kind: kind, player: bot),
    ],
    seed: seed,
    store: MemoryGameStore(),
    replay: replay,
    pacing: pacing,
  );
  addTearDown(c.dispose);
  return c;
}

/// [_controller] at [position].
GameController _at(Position position) =>
    _controller(_ScriptedBot(), seed: position.seed, replay: position.actions);

Future<void> _show(
  WidgetTester tester,
  GameController c, {
  bool showReasoningLive = false,
  bool showGuess = false,
  Future<NetWeights> Function() guessWeights = loadGuessWeights,
  bool showTeacher = false,
  int teacherDeals = 160,
  Player Function(int deals) teacher = overlayTeacher,
  AnswerMode mode = AnswerMode.jsonReason,
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: TableScreen(
        controller: c,
        catalog: builtInCatalog(),
        showReasoningLive: showReasoningLive,
        showGuess: showGuess,
        guessWeights: guessWeights,
        showTeacher: showTeacher,
        teacherDeals: teacherDeals,
        teacher: teacher,
        mode: mode,
      ),
    ),
  );
  await tester.pump();
}

/// Pushes the table over a `home` text, as the app does.
Future<void> _pushTable(
  WidgetTester tester,
  GameController c, {
  VoidCallback? onNewGame,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final nav = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    MaterialApp(
      navigatorKey: nav,
      theme: buildTheme(),
      home: const Text('home'),
    ),
  );
  unawaited(
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => TableScreen(
          controller: c,
          catalog: builtInCatalog(),
          onNewGame: onNewGame,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Menu'));
  await tester.pumpAndSettle();
}

/// Passes the upcard, draws from the stock and discards the first card in
/// hand, then waits for the opponent's whole turn. Returns the discard.
Future<Card> _playTurn(WidgetTester tester, GameController c) async {
  await tester.tap(find.text('Pass'));
  await tester.pump();
  await tester.tap(_stock);
  await tester.pump();
  final card = c.state.hands[0].first;
  await _tapCard(tester, card);
  await tester.tap(find.text('Discard $card'));
  await tester.pump();
  expect(c.state.turn, 0);
  expect(c.state.phase, Phase.draw);
  return card;
}

/// Taps the visible left edge of a card in the (overlapping) hand.
Future<void> _tapCard(WidgetTester tester, Card card) async {
  final f = find.bySemanticsLabel(card.toString());
  expect(f, findsOneWidget, reason: '$card is not shown');
  await tester.tapAt(tester.getTopLeft(f) + const Offset(4, 40));
  await tester.pump();
}

final _stock = find.bySemanticsLabel(RegExp(r'^Stock, \d+ cards$'));

/// Your arrangement as the screen shows it.
HandArrangement _shown(WidgetTester tester) =>
    tester.widget<ArrangedHand>(find.byType(ArrangedHand)).arrangement;

/// The card that follows [card] in its group, or null when it is last.
Card? _after(WidgetTester tester, Card card) {
  final g = _shown(tester).groups.firstWhere((g) => g.contains(card));
  final i = g.indexOf(card);
  return i + 1 < g.length ? g[i + 1] : null;
}

/// Drags [card] by its visible left edge so that its centre lands on [to].
Future<void> _dragCardTo(WidgetTester tester, Card card, Offset to) async {
  final r = tester.getRect(find.bySemanticsLabel(card.toString()));
  await tester.dragFrom(r.topLeft + const Offset(6, 60), to - r.center);
  await tester.pump();
}

final _discardPile = find.bySemanticsLabel(RegExp(r'^Discard pile'));

void main() {
  testWidgets('draw from stock, select, discard', (tester) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    expect(c.state.phase, Phase.draw);
    expect(c.state.turn, 0);

    expect(find.bySemanticsLabel('Stock, 31 cards'), findsOneWidget);
    await tester.tap(_stock);
    await tester.pump();
    expect(c.state.phase, Phase.discard);
    expect(c.state.hands[0], hasLength(11));

    final card = c.state.hands[0].first;
    expect(find.text('Discard $card'), findsNothing);
    await _tapCard(tester, card);
    expect(find.text('Discard $card'), findsOneWidget);
    await tester.tap(find.text('Discard $card'));
    await tester.pump();

    expect(c.state.hands[0], isNot(contains(card)));
    expect(
      c.state.history.where((h) => h.seat == 0).last.action,
      Discard(card),
    );
  });

  testWidgets('upcard offers take and pass', (tester) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final upcard = c.state.discardPile.last;
    expect(find.bySemanticsLabel('Discard pile, top $upcard'), findsOneWidget);
    expect(find.text('Take $upcard'), findsOneWidget);
    expect(find.text('Pass'), findsOneWidget);

    await tester.tap(find.text('Take $upcard'));
    await tester.pump();
    expect(c.state.hands[0], contains(upcard));
    expect(c.state.phase, Phase.discard);
    expect(find.text('Pass'), findsNothing);
  });

  testWidgets('status is not cut off at 360x640 and text scale 1.3', (
    tester,
  ) async {
    // Outside the fake clock, so the engine's "fonts changed" message arrives
    // before the screen is built.
    await tester.runAsync(() async {
      final font = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
      await font.load();
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    final c = _controller(_TakingBot(), name: 'gemma-4-e2b', kind: 'llm');
    await _show(tester, c, size: const Size(360, 640), textScale: 1.3);
    await _playTurn(tester, c);
    final status = find.textContaining('Your turn: draw a card.');
    expect(
      tester.renderObject<RenderParagraph>(status).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('the actions are buttons: primary filled, pinned on the right', (
    tester,
  ) async {
    final k = _at(knockPosition);
    await _show(tester, k);
    final knockCard = legalActions(k.state).whereType<Knock>().first.discard;

    await _tapCard(tester, knockCard);
    final move = find.widgetWithText(OutlinedButton, 'Move');
    final knock = find.widgetWithText(OutlinedButton, 'Knock');
    final discard = find.widgetWithText(FilledButton, 'Discard $knockCard');
    expect(move, findsOneWidget);
    expect(knock, findsOneWidget);
    expect(discard, findsOneWidget);
    final bar = tester.getRect(find.byType(ArrangedHand));
    expect(tester.getRect(discard).left, greaterThan(bar.center.dx));
    expect(tester.getRect(knock).right, lessThan(bar.center.dx));
    expect(tester.getRect(move).right, lessThan(tester.getRect(knock).left));
  });

  testWidgets('Discard with a gin possible warns and waits for a choice', (
    tester,
  ) async {
    final k = _at(ginPosition);
    await _show(tester, k);
    final ginCard = legalActions(k.state).whereType<Gin>().first.discard;
    final before = k.state;

    await _tapCard(tester, ginCard);
    await tester.tap(find.text('Discard $ginCard'));
    await tester.pumpAndSettle();
    expect(
      find.text('You can go gin with this card. Discard anyway?'),
      findsOneWidget,
    );
    expect(identical(k.state, before), isTrue);
    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(of: dialog, matching: find.text('Gin')),
      findsOneWidget,
    );

    // Closing the warning without a choice discards nothing.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(identical(k.state, before), isTrue);

    await tester.tap(find.text('Discard $ginCard'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Discard')),
    );
    await tester.pumpAndSettle();
    expect(
      k.state.history.where((h) => h.seat == 0).last.action,
      Discard(ginCard),
    );
  });

  testWidgets('a gin card dropped on the discard pile warns first', (
    tester,
  ) async {
    final k = _at(ginPosition);
    await _show(tester, k);
    final ginCard = legalActions(k.state).whereType<Gin>().first.discard;
    final before = k.state;

    // Selecting first rebuilds the screen, so the hand knows where the pile is.
    await _tapCard(tester, ginCard);
    await _dragCardTo(tester, ginCard, tester.getCenter(_discardPile));
    await tester.pumpAndSettle();
    expect(
      find.text('You can go gin with this card. Discard anyway?'),
      findsOneWidget,
    );
    expect(identical(k.state, before), isTrue);

    final dialog = find.byType(AlertDialog);
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Discard')),
    );
    await tester.pumpAndSettle();
    expect(
      k.state.history.where((h) => h.seat == 0).last.action,
      Discard(ginCard),
    );
  });

  testWidgets('Gin in the warning goes gin', (tester) async {
    final k = _at(ginPosition);
    await _show(tester, k);
    final ginCard = legalActions(k.state).whereType<Gin>().first.discard;

    await _tapCard(tester, ginCard);
    await tester.tap(find.text('Discard $ginCard'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('Gin')),
    );
    await tester.pumpAndSettle();
    expect(k.state.phase, anyOf(Phase.handOver, Phase.gameOver));
    expect(k.state.history.where((h) => h.seat == 0).last.action, Gin(ginCard));
  });

  testWidgets('taps while the AI thinks do nothing', (tester) async {
    final bot = _ScriptedBot()..gate = Completer();
    final pacing = SteppedPacing();
    final c = _controller(bot, pacing: pacing);
    await _show(tester, c);
    // Two fast taps: only the first counts.
    await tester.tap(find.text('Pass'));
    await tester.tap(find.text('Pass'), warnIfMissed: false);
    await tester.pump();
    expect(c.state.history, hasLength(1));
    expect(c.thinkingSeat, 1);

    for (var i = 0; i < 12; i++) {
      pacing.tick();
    }
    await tester.pump();
    expect(find.text('Thinking 1.2s'), findsOneWidget);

    final before = c.state;
    await tester.tap(_stock);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Discard pile')));
    await _tapCard(tester, before.hands[0].first);
    await tester.pump();
    expect(find.textContaining('Discard '), findsNothing);
    expect(find.text('Pass'), findsNothing);
    expect(find.textContaining('Take '), findsNothing);
    expect(c.state, same(before));
    expect(c.humanLegal, isEmpty);

    bot.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(c.thinkingSeat, isNull);
    expect(find.textContaining('Thinking'), findsNothing);
    expect(c.humanLegal, isNotEmpty);
  });

  testWidgets('reason hidden unless showReasoningLive', (tester) async {
    for (final live in [false, true]) {
      final c = _controller(_ScriptedBot(reason: 'Keeping my spades'));
      await _show(tester, c, showReasoningLive: live);
      await tester.tap(find.text('Pass'));
      await tester.pump();
      expect(c.lastDecision[1]?.reason, 'Keeping my spades');
      expect(
        find.textContaining('Keeping my spades'),
        live ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  // Qwen3.5 0.8B always plays in score mode; Gemma 4 E2B follows the app.
  for (final (name, mode, live, shown) in [
    ('qwen3.5-0.8b', AnswerMode.jsonReason, true, true),
    ('gemma-4-e2b', AnswerMode.score, true, true),
    ('qwen3.5-0.8b', AnswerMode.jsonReason, false, false),
    ('gemma-4-e2b', AnswerMode.jsonReason, true, false),
    ('Greedy bot', AnswerMode.score, true, false),
  ]) {
    testWidgets('the table says $name plays without reasons: $shown '
        '(app mode ${mode.wire}, live $live)', (tester) async {
      final c = _controller(_ScriptedBot(), name: name);
      await _show(tester, c, showReasoningLive: live, mode: mode);
      final note = find.descendant(
        of: find.byType(SeatHeader),
        matching: find.text('This model plays without reasons.'),
      );
      expect(note, shown ? findsOneWidget : findsNothing);
      if (shown) {
        expect(tester.widget<Text>(note).style!.color, AppColors.muted);
      }
      await tester.tap(find.text('Pass'));
      await tester.pump();
      expect(note, shown ? findsOneWidget : findsNothing);
    });

    testWidgets('the hand history says $name plays without reasons: $shown '
        '(app mode ${mode.wire}, live $live)', (tester) async {
      final c = _controller(_ScriptedBot(), name: name);
      await _show(tester, c, showReasoningLive: live, mode: mode);
      await tester.tap(find.text('Pass'));
      await tester.pump();
      await tester.tap(find.byTooltip('Hand history'));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      expect(
        find.descendant(
          of: sheet,
          matching: find.text('This model plays without reasons.'),
        ),
        shown ? findsOneWidget : findsNothing,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.textContaining("reasons shown"),
        ),
        live && !shown ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('fits 360x640 at text scale 1.3', (tester) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c, size: const Size(360, 640), textScale: 1.3);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Take ${c.state.discardPile.last}'));
    await tester.pump();
    final hand = c.state.hands[0];
    expect(hand, hasLength(11));
    await _tapCard(tester, hand.first);
    expect(tester.takeException(), isNull);
    for (final card in hand) {
      expect(find.bySemanticsLabel(card.toString()), findsOneWidget);
    }
    expect(find.bySemanticsLabel('Face-down card'), findsNWidgets(10));
    expect(find.text('Discard ${hand.first}'), findsOneWidget);
  });

  testWidgets('a new controller is started', (tester) async {
    final c1 = _controller(_ScriptedBot());
    await _show(tester, c1);
    final c2 = _controller(_ScriptedBot());
    await _show(tester, c2);
    await tester.pump();
    expect(c2.humanLegal, isNotEmpty);
    expect(find.text('Pass'), findsOneWidget);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    expect(c2.state.history.first.seat, 0);
    expect(c2.state.history.first.action, const PassUpcard());
  });

  testWidgets('top bar has menu and hand history and does not leave', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: buildTheme(),
        home: const Text('home'),
      ),
    );
    unawaited(
      nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => TableScreen(controller: c, catalog: builtInCatalog()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsOneWidget);
    expect(find.byTooltip('Menu'), findsOneWidget);
    expect(find.byTooltip('Hand history'), findsOneWidget);
    await tester.tap(find.byTooltip('Menu'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('Menu opens a sheet with the hand, scores and three rows', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _pushTable(tester, c);
    await _openMenu(tester);
    expect(find.text('Hand 1 vs Greedy bot'), findsOneWidget);
    expect(find.text('You 0, Greedy bot 0 · game to 100'), findsOneWidget);
    expect(find.text('Back to home'), findsOneWidget);
    expect(find.text('Rules'), findsOneWidget);
    expect(find.text('New game'), findsOneWidget);
    expect(find.text('Back to the game'), findsOneWidget);
    for (final row in ['Back to home', 'Rules', 'New game']) {
      expect(
        tester.getSize(find.bySemanticsLabel(RegExp('^$row'))).height,
        greaterThanOrEqualTo(64),
      );
    }
    await tester.tap(find.text('Back to the game'));
    await tester.pumpAndSettle();
    expect(find.text('Back to home'), findsNothing);
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('Back to home pops the table', (tester) async {
    final c = _controller(_ScriptedBot());
    await _pushTable(tester, c);
    await _openMenu(tester);
    await tester.tap(find.text('Back to home'));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('Rules opens the Rules screen, and back returns to the table', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _pushTable(tester, c);
    await _openMenu(tester);
    await tester.tap(find.text('Rules'));
    await tester.pumpAndSettle();
    expect(find.byType(RulesScreen), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(RulesScreen), findsNothing);
    expect(find.byType(TableScreen), findsOneWidget);
  });

  testWidgets('New game, then Cancel, keeps the table and the game', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    var asked = 0;
    await _pushTable(tester, c, onNewGame: () => asked++);
    final before = c.state;
    await _openMenu(tester);
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(TableScreen), findsOneWidget);
    expect(identical(c.state, before), isTrue);
    expect(asked, 0);
  });

  testWidgets('New game, confirmed, leaves the table and asks for a game', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    var asked = 0;
    await _pushTable(tester, c, onNewGame: () => asked++);
    await _openMenu(tester);
    await tester.tap(find.text('New game'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End game'));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsNothing);
    expect(find.text('home'), findsOneWidget);
    expect(asked, 1);
  });

  testWidgets('opponent cards are 28 wide, 10 apart', (tester) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final backs = find.bySemanticsLabel('Face-down card');
    expect(backs, findsNWidgets(10));
    final first = tester.getRect(backs.at(0));
    final second = tester.getRect(backs.at(1));
    expect(first.width, 28);
    expect((second.left - first.left).abs(), 10);
  });

  testWidgets('opponent cards sit in the name bar, right of the name', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final backs = find.descendant(
      of: find.byType(SeatHeader),
      matching: find.bySemanticsLabel('Face-down card'),
    );
    expect(backs, findsNWidgets(10));
    final name = tester.getRect(find.text('Greedy bot'));
    expect(tester.getRect(backs.first).left, greaterThan(name.left));
  });

  testWidgets('the thinking chip takes the place of the opponent cards', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(
          body: SeatHeader(
            name: 'Greedy bot',
            score: 0,
            cards: 10,
            thinking: Duration(milliseconds: 1200),
          ),
        ),
      ),
    );
    expect(find.text('Thinking 1.2s'), findsOneWidget);
    expect(find.bySemanticsLabel('Face-down card'), findsNothing);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(
          body: SeatHeader(name: 'Greedy bot', score: 0, cards: 10),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Face-down card'), findsNWidgets(10));
  });

  testWidgets('thinking chip shows three dots', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(
          body: SeatHeader(
            name: 'Greedy bot',
            score: 0,
            thinking: Duration(milliseconds: 1200),
          ),
        ),
      ),
    );
    expect(find.text('Thinking 1.2s'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      expect(find.byKey(ValueKey('thinking-dot-$i')), findsOneWidget);
    }
  });

  testWidgets('a drawn card is last and New, the others stay in their groups', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    final before = _shown(tester).groups;
    expect(find.text('New'), findsNothing);

    await tester.tap(_stock);
    await tester.pumpAndSettle();
    final drawn = c.state.hands[0].last;
    final after = _shown(tester);
    expect(after.fresh, drawn);
    expect(after.groups.take(before.length), before);
    expect(after.groups.last, [drawn]);
    expect(find.text('New'), findsOneWidget);
    expect(tester.getSemantics(find.bySemanticsLabel('$drawn')).value, 'New');
    final last = tester.getRect(find.bySemanticsLabel('$drawn'));
    for (final card in c.state.hands[0]) {
      if (card == drawn) continue;
      final r = tester.getRect(find.bySemanticsLabel('$card'));
      expect(r.top, lessThanOrEqualTo(last.top));
      if ((r.top - last.top).abs() < 1) expect(r.left, lessThan(last.left));
    }
    expect(find.text('Tap a card to discard or move it'), findsOneWidget);
  });

  testWidgets('a drop on the discard pile discards the card', (tester) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    await tester.tap(_stock);
    await tester.pump();
    final card = c.state.hands[0].first;
    await _dragCardTo(tester, card, tester.getCenter(_discardPile));
    expect(c.state.hands[0], isNot(contains(card)));
    expect(
      c.state.history.where((h) => h.seat == 0).last.action,
      Discard(card),
    );
  });

  testWidgets('the card taken this turn stays: no discard, by tap', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final upcard = c.state.discardPile.last;
    await tester.tap(find.text('Take $upcard'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // The taken card has flown in.
    await tester.pump(const Duration(seconds: 1));

    await _tapCard(tester, upcard);
    final keep = find.widgetWithText(OutlinedButton, 'Keep it this turn');
    expect(keep, findsOneWidget);
    expect(tester.widget<OutlinedButton>(keep).onPressed, isNull);
    expect(find.text('Discard $upcard'), findsNothing);
  });

  testWidgets('a drop in the middle of the table puts the card back', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    await tester.tap(_stock);
    await tester.pump();
    final before = c.state;
    final shown = _shown(tester);
    final card = shown.cards.first;
    final stock = tester.getRect(_stock);
    await _dragCardTo(tester, card, Offset(195, stock.bottom + 20));
    await tester.pump(const Duration(seconds: 1));
    expect(c.state, same(before));
    expect(_shown(tester), shown);
  });

  testWidgets('Sort · 2 ways switches the grouping and the deadwood follows', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot(), seed: twoWaysSeed);
    await _show(tester, c);
    final ways = meldChoices(c.state.hands[0]);
    final sort = find.text('Sort · ${ways.length} ways');
    expect(sort, findsOneWidget);
    Finder deadwood(int points) => find.textContaining(
      RegExp('^Deadwood $points( |\$)'),
      findRichText: true,
    );
    expect(deadwood(ways[0].deadwoodPoints), findsOneWidget);
    expect(find.textContaining('best', findRichText: true), findsNothing);

    await tester.tap(sort);
    await tester.pump();
    final second = _shown(tester);
    expect(second.deadwoodPoints, ways[1].deadwoodPoints);
    expect(deadwood(ways[1].deadwoodPoints), findsOneWidget);
    if (ways[1].deadwoodPoints > ways[0].deadwoodPoints) {
      expect(
        find.text(
          'Deadwood ${ways[1].deadwoodPoints} · best '
          '${ways[0].deadwoodPoints}',
          findRichText: true,
        ),
        findsOneWidget,
      );
    }
    for (var i = 2; i < ways.length; i++) {
      await tester.tap(sort);
      await tester.pump();
    }
    await tester.tap(sort);
    await tester.pump();
    expect(_shown(tester), HandArrangement.sorted(c.state.hands[0]));
    expect(deadwood(ways[0].deadwoodPoints), findsOneWidget);
  });

  testWidgets('you can rearrange while the opponent thinks', (tester) async {
    final bot = _ScriptedBot()..gate = Completer();
    final c = _controller(bot);
    await _show(tester, c);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    expect(c.thinkingSeat, 1);
    final cards = _shown(tester).cards;

    await _tapCard(tester, cards.first);
    await tester.tap(find.text('Move'));
    await tester.pump();
    await _tapCard(tester, cards.last);
    expect(_after(tester, cards.last), cards.first);

    final target = tester.getRect(find.bySemanticsLabel('${cards[1]}'));
    await _dragCardTo(tester, cards[2], target.center - const Offset(12, 0));
    expect(_after(tester, cards[2]), cards[1]);
    expect(c.state.history, hasLength(1));
    bot.gate!.complete();
    await tester.pump();
  });

  testWidgets('a drag goes on when the opponent moves meanwhile', (
    tester,
  ) async {
    final bot = _ScriptedBot()..gate = Completer();
    final c = _controller(bot);
    await _show(tester, c);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    final cards = _shown(tester).cards;
    final card = cards.first;
    final target = tester.getRect(find.bySemanticsLabel('${cards.last}'));
    final r = tester.getRect(find.bySemanticsLabel('$card'));
    final grab = r.topLeft + const Offset(6, 60);
    final gesture = await tester.startGesture(grab);
    await gesture.moveBy(const Offset(0, -20));
    await tester.pump();

    bot.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(c.state.history, hasLength(2));

    await gesture.moveTo(
      grab + (target.center + const Offset(12, 0) - r.center),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();
    expect(_after(tester, cards.last), card);
    expect(_shown(tester).cards.toSet(), c.state.hands[0].toSet());
  });

  testWidgets('a new controller while a card is selected starts sorted', (
    tester,
  ) async {
    final c1 = _controller(_ScriptedBot());
    await _show(tester, c1);
    final cards = _shown(tester).cards;
    await _tapCard(tester, cards.first);
    await tester.tap(find.text('Move'));
    await tester.pump();
    await _tapCard(tester, cards.last);
    await _tapCard(tester, cards[3]);
    expect(find.text('Move'), findsOneWidget);

    final c2 = _controller(_ScriptedBot(), seed: 2);
    await _show(tester, c2);
    await tester.pump();
    expect(_shown(tester), HandArrangement.sorted(c2.state.hands[0]));
    expect(find.text('Move'), findsNothing);
    expect(
      tester.widget<ArrangedHand>(find.byType(ArrangedHand)).selected,
      isNull,
    );
    for (final card in c1.state.hands[0]) {
      if (c2.state.hands[0].contains(card)) continue;
      expect(find.bySemanticsLabel('$card'), findsNothing);
    }
  });

  testWidgets('11 cards and one selected fit 360x640 at text scale 1.3', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final font = FontLoader('Inter')
        ..addFont(rootBundle.load('assets/fonts/Inter.ttf'));
      await font.load();
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    final c = _controller(_ScriptedBot());
    await _show(tester, c, size: const Size(360, 640), textScale: 1.3);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    await tester.tap(_stock);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final hand = c.state.hands[0];
    expect(hand, hasLength(11));
    await _tapCard(tester, hand[4]);
    expect(tester.takeException(), isNull);
    for (final card in hand) {
      final r = tester.getRect(find.bySemanticsLabel('$card'));
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(360));
      expect(r.bottom, lessThanOrEqualTo(640));
    }
    final status = find.text('Your turn: discard a card.');
    expect(
      tester.renderObject<RenderParagraph>(status).didExceedMaxLines,
      isFalse,
    );
    expect(find.text('Move'), findsOneWidget);
    expect(find.text('Discard ${hand[4]}'), findsOneWidget);
  });

  testWidgets('Hand history lists this hand newest first, stock card hidden', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final upcard = c.state.discardPile.last;
    final mine = await _playTurn(tester, c);
    final theirs = c.state.discardPile.last;
    await tester.tap(find.byTooltip('Hand history'));
    await tester.pumpAndSettle();
    expect(find.text('Hand 1 so far'), findsOneWidget);
    expect(find.text('Newest first'), findsOneWidget);
    final rows = [
      find.bySemanticsLabel(
        '4. Greedy bot: Drew from the stock, discarded $theirs',
      ),
      find.bySemanticsLabel('3. You: Drew from the stock, discarded $mine'),
      find.bySemanticsLabel('2. Greedy bot: Passed on the upcard $upcard'),
      find.bySemanticsLabel('1. You: Passed on the upcard $upcard'),
    ];
    for (final r in rows) {
      expect(r, findsOneWidget);
    }
    for (var i = 1; i < rows.length; i++) {
      expect(
        tester.getTopLeft(rows[i]).dy,
        greaterThan(tester.getTopLeft(rows[i - 1]).dy),
      );
    }
  });

  testWidgets('Hand history shows a card taken from the discard', (
    tester,
  ) async {
    final c = _controller(_TakingBot());
    await _show(tester, c);
    final taken = await _playTurn(tester, c);
    final discarded = c.state.discardPile.last;
    await tester.tap(find.byTooltip('Hand history'));
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel(
        '4. Greedy bot: Took $taken from the discard, discarded $discarded',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Hand history shows reasons only with showReasoningLive', (
    tester,
  ) async {
    for (final live in [false, true]) {
      final c = _controller(_ScriptedBot(reason: 'Keeping my spades'));
      await _show(tester, c, showReasoningLive: live);
      await tester.tap(find.text('Pass'));
      await tester.pump();
      await tester.tap(find.byTooltip('Hand history'));
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      expect(
        find.descendant(
          of: sheet,
          matching: find.textContaining('Keeping my spades'),
        ),
        live ? findsOneWidget : findsNothing,
      );
      expect(
        find.descendant(
          of: sheet,
          matching: find.text("Newest first · Greedy bot's reasons shown"),
        ),
        live ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Hand history follows moves made while it is open', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final upcard = c.state.discardPile.last;
    await tester.tap(find.byTooltip('Hand history'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp(r'^1\. ')), findsNothing);
    c.act(const PassUpcard());
    await tester.pump();
    await tester.pump();
    expect(
      find.bySemanticsLabel('2. Greedy bot: Passed on the upcard $upcard'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('1. You: Passed on the upcard $upcard'),
      findsOneWidget,
    );
  });

  testWidgets('Hand history shows the moves of a continued game', (
    tester,
  ) async {
    final upcard = newGame(1).discardPile.last;
    final c = _controller(_ScriptedBot(), replay: const ['pass']);
    await _show(tester, c);
    await tester.pump();
    await tester.tap(find.byTooltip('Hand history'));
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel('1. You: Passed on the upcard $upcard'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('2. Greedy bot: Passed on the upcard $upcard'),
      findsOneWidget,
    );
  });

  testWidgets('Hand history closes with Close, a swipe down or a tap outside', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    Future<void> open() async {
      await tester.tap(find.byTooltip('Hand history'));
      await tester.pumpAndSettle();
      expect(find.text('Hand 1 so far'), findsOneWidget);
    }

    await open();
    final sheet = tester.getRect(find.byType(BottomSheet));
    expect(sheet.top, closeTo(96, 1));
    expect(sheet.bottom, 844);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Hand 1 so far'), findsNothing);

    await open();
    await tester.fling(find.text('Hand 1 so far'), const Offset(0, 500), 1500);
    await tester.pumpAndSettle();
    expect(find.text('Hand 1 so far'), findsNothing);

    await open();
    await tester.tapAt(const Offset(195, 40));
    await tester.pumpAndSettle();
    expect(find.text('Hand 1 so far'), findsNothing);
  });

  group("the opponent's guess", () {
    final chips = find.byKey(const ValueKey('arranged-hand-guess'));

    /// The guess weights, read outside the fake clock of the test.
    Future<NetWeights> weights(WidgetTester tester) async =>
        (await tester.runAsync(loadGuessWeights))!;

    /// Gives [net] as the table's loader would, inside the test's clock.
    Future<NetWeights> Function() loaded(NetWeights net) =>
        () async => net;

    /// Each card of your hand and its chip's text, as the table shows them.
    void expectGuesses(WidgetTester tester, GameController c, NetWeights net) {
      final hand = c.state.hands[0];
      final chances = guessChances(
        viewFor(c.state, 1),
        net,
        handSize: hand.length,
      );
      expect(chips, findsNWidgets(hand.length));
      for (final card in hand) {
        final bit = card.suit.index * 13 + card.rank - 1;
        final percent = '${(chances[bit] * 100).round()}%';
        expect(
          find.descendant(
            of: find.descendant(
              of: find.byType(ArrangedHand),
              matching: find.bySemanticsLabel(card.toString()),
            ),
            matching: find.text(percent),
          ),
          findsOneWidget,
          reason: '$card',
        );
      }
    }

    testWidgets('with the switch on, one chip per card, after every move', (
      tester,
    ) async {
      final net = await weights(tester);
      final c = _controller(_ScriptedBot());
      await _show(tester, c, showGuess: true, guessWeights: loaded(net));
      await tester.pump();
      expectGuesses(tester, c, net);

      await tester.tap(find.text('Pass'));
      await tester.pump();
      await tester.tap(_stock);
      await tester.pump();
      expect(c.state.hands[0], hasLength(11));
      expectGuesses(tester, c, net);
    });

    testWidgets('a card the opponent saw you take shows 100%', (tester) async {
      final net = await weights(tester);
      final c = _controller(_ScriptedBot());
      await _show(tester, c, showGuess: true, guessWeights: loaded(net));
      await tester.pump();
      final upcard = c.state.discardPile.last;
      await tester.tap(find.text('Take $upcard'));
      await tester.pump();
      expect(
        find.descendant(
          of: find.descendant(
            of: find.byType(ArrangedHand),
            matching: find.bySemanticsLabel(upcard.toString()),
          ),
          matching: find.text('100%'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the chips come once the weights are loaded', (tester) async {
      final net = await weights(tester);
      final loading = Completer<NetWeights>();
      final c = _controller(_ScriptedBot());
      await _show(
        tester,
        c,
        showGuess: true,
        guessWeights: () => loading.future,
      );
      await tester.pump();
      expect(chips, findsNothing);
      loading.complete(net);
      // One pump runs the loader's callback, the next builds the chips.
      await tester.pump();
      await tester.pump();
      expectGuesses(tester, c, net);
    });

    testWidgets('with the switch off, no chips', (tester) async {
      final net = await weights(tester);
      final c = _controller(_ScriptedBot());
      await _show(tester, c, guessWeights: loaded(net));
      await tester.pump();
      expect(chips, findsNothing);
    });

    testWidgets('no chips once the hand is over', (tester) async {
      final net = await weights(tester);
      final k = _at(ginPosition);
      await _show(tester, k, showGuess: true, guessWeights: loaded(net));
      await tester.pump();
      expect(chips, findsWidgets);
      final ginCard = legalActions(k.state).whereType<Gin>().first.discard;
      await _tapCard(tester, ginCard);
      await tester.tap(find.text('Discard $ginCard'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Gin'),
        ),
      );
      await tester.pumpAndSettle();
      expect(k.state.phase, anyOf(Phase.handOver, Phase.gameOver));
      expect(chips, findsNothing);
    });
  });

  group("the Teacher's values", () {
    final tableChips = find.byKey(const ValueKey('table-teacher'));
    final handChips = find.byKey(const ValueKey('arranged-hand-teacher'));
    Finder chipIn(Finder of) =>
        find.descendant(of: of, matching: tableChips);
    Finder handChipOf(Card card) => find.descendant(
      of: find.descendant(
        of: find.byType(ArrangedHand),
        matching: find.bySemanticsLabel(card.toString()),
      ),
      matching: handChips,
    );
    String textIn(WidgetTester tester, Finder chip) => tester
        .widget<Text>(find.descendant(of: chip, matching: find.byType(Text)))
        .data!;
    bool filled(WidgetTester tester, Finder chip) =>
        (tester.widget<Container>(chip).decoration! as BoxDecoration).color ==
        AppColors.teal;

    testWidgets('the upcard: chips on the stock and the pile, from your view '
        "with your legal actions; the Teacher's move filled", (tester) async {
      final fake = _FakeTeacher();
      final c = _controller(_ScriptedBot());
      await _show(tester, c, showTeacher: true, teacher: fake.call);
      await tester.pump();
      final legal = c.humanLegal;
      expect(legal, hasLength(2));
      expect(fake.asked, hasLength(1));
      expect(fake.asked.single.legal, legal);
      expect(fake.asked.single.view.seat, 0);
      expect(fake.asked.single.view.hand, c.state.hands[0]);
      expect(fake.made, [160]);

      final pass = legal.whereType<PassUpcard>().single;
      final take = legal.whereType<TakeUpcard>().single;
      expect(textIn(tester, chipIn(_stock)), _FakeTeacher.textOf(legal, pass));
      expect(
        textIn(tester, chipIn(_discardPile)),
        _FakeTeacher.textOf(legal, take),
      );
      final best = _FakeTeacher.bestOf(legal);
      expect(filled(tester, chipIn(_stock)), best == pass);
      expect(filled(tester, chipIn(_discardPile)), best == take);
      expect(handChips, findsNothing);
      expect(
        tester.getSemantics(_discardPile).value,
        'Teacher ${_FakeTeacher.textOf(legal, take)}'
        "${best == take ? ", Teacher's move" : ''}",
      );
    });

    testWidgets('the draw: chips on the stock and the pile', (tester) async {
      final fake = _FakeTeacher();
      final c = _controller(_ScriptedBot());
      await _show(tester, c, showTeacher: true, teacher: fake.call);
      await _playTurn(tester, c);
      await tester.pump();
      final legal = c.humanLegal;
      expect(legal.whereType<DrawStock>(), hasLength(1));
      final take = legal.whereType<TakeDiscard>().single;
      expect(
        textIn(tester, chipIn(_stock)),
        _FakeTeacher.textOf(legal, const DrawStock()),
      );
      expect(
        textIn(tester, chipIn(_discardPile)),
        _FakeTeacher.textOf(legal, take),
      );
      expect(filled(tester, chipIn(_discardPile)), isTrue);
      expect(filled(tester, chipIn(_stock)), isFalse);
    });

    testWidgets('the discard: one chip per hand card; the Knock button shows '
        "its value; the Teacher's knock marks its card", (tester) async {
      final fake = _FakeTeacher();
      final k = _at(knockPosition);
      await _show(tester, k, showTeacher: true, teacher: fake.call);
      await tester.pump();
      final legal = k.humanLegal;
      final hand = k.state.hands[0];
      expect(handChips, findsNWidgets(hand.length));
      expect(tableChips, findsNothing);
      final knock = _FakeTeacher.bestOf(legal) as Knock;
      for (final card in hand) {
        expect(
          textIn(tester, handChipOf(card)),
          _FakeTeacher.textOf(legal, Discard(card)),
          reason: '$card',
        );
        expect(
          filled(tester, handChipOf(card)),
          card == knock.discard,
          reason: '$card',
        );
      }

      await _tapCard(tester, knock.discard);
      final button = find.ancestor(
        of: find.text('Knock'),
        matching: find.byType(OutlinedButton),
      );
      expect(button, findsOneWidget);
      expect(
        textIn(tester, chipIn(button)),
        _FakeTeacher.textOf(legal, knock),
      );
      expect(filled(tester, chipIn(button)), isTrue);
    });

    testWidgets('until the Teacher answers, the chips show "…"', (
      tester,
    ) async {
      final fake = _FakeTeacher(hold: true);
      final c = _controller(_ScriptedBot());
      await _show(tester, c, showTeacher: true, teacher: fake.call);
      await tester.pump();
      expect(textIn(tester, chipIn(_stock)), '…');
      expect(textIn(tester, chipIn(_discardPile)), '…');
      // You can play meanwhile.
      await tester.tap(find.text('Pass'));
      await tester.pump();
      expect(c.state.history.first.action, const PassUpcard());
    });

    testWidgets('with the switch off, no chips and no Teacher', (
      tester,
    ) async {
      final fake = _FakeTeacher();
      final k = _at(knockPosition);
      await _show(tester, k, teacher: fake.call);
      await tester.pump();
      expect(handChips, findsNothing);
      expect(tableChips, findsNothing);
      expect(fake.asked, isEmpty);
      expect(fake.made, isEmpty);
    });

    testWidgets('a result that arrives after you moved is not shown', (
      tester,
    ) async {
      final fake = _FakeTeacher(hold: true);
      final c = _controller(_ScriptedBot());
      await _show(tester, c, showTeacher: true, teacher: fake.call);
      await tester.pump();
      final legal = fake.asked.single.legal;
      final upcard = c.state.discardPile.last;
      await tester.tap(find.text('Take $upcard'));
      await tester.pump();
      expect(c.state.phase, Phase.discard);
      expect(fake.asked, hasLength(2));

      fake.held.first.complete(_FakeTeacher.answer(legal));
      await tester.pump();
      await tester.pump();
      expect(tableChips, findsNothing);
      final discards = c.humanLegal.whereType<Discard>().toList();
      expect(handChips, findsNWidgets(discards.length));
      for (final Discard(:card) in discards) {
        expect(textIn(tester, handChipOf(card)), '…', reason: '$card');
      }

      fake.held.last.complete(_FakeTeacher.answer(fake.asked.last.legal));
      await tester.pump();
      await tester.pump();
      final now = fake.asked.last.legal;
      final card = now.whereType<Discard>().first.card;
      expect(
        textIn(tester, handChipOf(card)),
        _FakeTeacher.textOf(now, Discard(card)),
      );
    });

    testWidgets('the Teacher plays the chosen deals; a new choice asks again '
        'for the same move', (tester) async {
      final fake = _FakeTeacher(hold: true);
      final c = _controller(_ScriptedBot());
      await _show(
        tester,
        c,
        showTeacher: true,
        teacherDeals: 640,
        teacher: fake.call,
      );
      await tester.pump();
      expect(fake.made, [640]);
      expect(fake.asked.single.deals, 640);

      await _show(tester, c, showTeacher: true, teacher: fake.call);
      await tester.pump();
      expect(fake.made, [640, 160]);
      expect(fake.asked, hasLength(2));
      expect(fake.asked.last.deals, 160);
      expect(identical(fake.asked.last.legal, fake.asked.first.legal), isTrue);
      expect(textIn(tester, chipIn(_stock)), '…');

      // The 640-deal answer comes too late: it shows nothing.
      final legal = fake.asked.first.legal;
      fake.held.first.complete(_FakeTeacher.answer(legal));
      await tester.pump();
      await tester.pump();
      expect(textIn(tester, chipIn(_stock)), '…');
    });
  });
}
