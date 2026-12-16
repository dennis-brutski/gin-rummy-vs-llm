import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/ui/arranged_hand.dart';
import 'package:gin_app/src/ui/hand_view.dart';
import 'package:gin_app/src/ui/playing_card.dart';
import 'package:gin_app/src/ui/rules_screen.dart';
import 'package:gin_app/src/ui/seat_header.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'support/memory_added_models_file.dart';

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

/// A bot that takes every discard, and the upcard too when [upcard] is set,
/// and discards its first legal card.
class _TakingBot implements Player {
  _TakingBot({this.upcard = false});

  final bool upcard;

  @override
  String get name => 'scripted';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      Decision(
        legal.firstWhere(
          (a) =>
              a is TakeDiscard ||
              (upcard ? a is TakeUpcard : a is PassUpcard) ||
              a is Discard,
        ),
      );
}

GameController _controller(
  Player bot, {
  int seed = 1,
  List<String> replay = const [],
  String name = 'Greedy bot',
}) => GameController(
  seats: [
    SeatInfo(name: 'You', kind: 'human', player: HumanPlayer()),
    SeatInfo(name: name, kind: 'bot', player: bot),
  ],
  seed: seed,
  store: MemoryGameStore(),
  replay: replay,
);

Future<void> _show(
  WidgetTester tester,
  GameController c, {
  bool showReasoningLive = false,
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
  await tester.pump(const Duration(seconds: 1));
  expect(c.state.turn, 0);
  expect(c.state.phase, Phase.draw);
  return card;
}

/// Unmounts the screen and stops the controller so no timer is left.
Future<void> _close(WidgetTester tester, GameController c) async {
  await tester.pumpWidget(const SizedBox());
  c.dispose();
  await tester.pump(const Duration(seconds: 1));
}

/// Taps the visible left edge of a card in the (overlapping) hand.
Future<void> _tapCard(WidgetTester tester, Card card) async {
  final f = find.bySemanticsLabel(card.toString());
  expect(f, findsOneWidget, reason: '$card is not shown');
  await tester.tapAt(tester.getTopLeft(f) + const Offset(4, 40));
  await tester.pump();
}

final _stock = find.bySemanticsLabel(RegExp(r'^Stock, \d+ cards$'));

/// Confirms the knock sheet's preselected choice when it is open.
Future<void> _confirmKnockSheet(WidgetTester tester) async {
  await tester.pumpAndSettle();
  final confirm = find.textContaining(RegExp(r'^Knock with \d+$'));
  if (confirm.evaluate().isEmpty) return;
  await tester.tap(confirm);
  await tester.pumpAndSettle();
}

/// A position from Greedy self-play where seat 0 is to discard, may knock
/// with some cards but not others, and cannot go gin.
Future<(int, List<String>)> _knockPosition() async {
  for (var seed = 1; seed < 500; seed++) {
    var s = newGame(seed);
    final bots = [GreedyPlayer(), GreedyPlayer()];
    while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
      final legal = legalActions(s);
      if (s.turn == 0 && s.phase == Phase.discard) {
        final knocks = legal.whereType<Knock>().length;
        final discards = legal.whereType<Discard>().length;
        final gin = legal.any((a) => a is Gin || a is BigGin);
        if (!gin && knocks > 0 && knocks < discards) {
          return (seed, [for (final h in s.history) h.action.id]);
        }
      }
      final d = await bots[s.turn].decide(viewFor(s, s.turn), legal);
      s = apply(s, d.action);
    }
  }
  throw StateError('no knock position found');
}

/// A position from Greedy self-play where seat 0 is to discard and may go
/// gin (not big gin) by discarding a card it did not take this turn.
Future<(int, List<String>)> _ginPosition() async {
  for (var seed = 1; seed < 5000; seed++) {
    var s = newGame(seed);
    final bots = [GreedyPlayer(), GreedyPlayer()];
    while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
      final legal = legalActions(s);
      if (s.turn == 0 && s.phase == Phase.discard) {
        final gin = legal.whereType<Gin>().where(
          (g) =>
              g.discard != s.takenThisTurn &&
              legal.contains(Discard(g.discard)),
        );
        if (gin.isNotEmpty && !legal.any((a) => a is BigGin)) {
          return (seed, [for (final h in s.history) h.action.id]);
        }
      }
      final d = await bots[s.turn].decide(viewFor(s, s.turn), legal);
      s = apply(s, d.action);
    }
  }
  throw StateError('no gin position found');
}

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

/// A seed whose first hand for seat 0 has more than one way to group it.
int _twoWaysSeed() {
  for (var seed = 1; seed < 5000; seed++) {
    if (meldChoices(newGame(seed).hands[0]).length > 1) return seed;
  }
  throw StateError('no hand with two ways');
}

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
    await _close(tester, c);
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
    await _close(tester, c);
  });

  testWidgets('status names the card the opponent took from the discard', (
    tester,
  ) async {
    final c = _controller(_TakingBot());
    await _show(tester, c);
    final taken = await _playTurn(tester, c);
    final discarded = c.state.discardPile.last;
    expect(
      find.text(
        'Greedy bot took $taken from the discard and discarded $discarded. '
        'Your turn: draw a card.',
      ),
      findsOneWidget,
    );
    await _close(tester, c);
  });

  testWidgets('status says the opponent took the upcard', (tester) async {
    final c = _controller(_TakingBot(upcard: true));
    await _show(tester, c);
    final upcard = c.state.discardPile.last;
    await tester.tap(find.text('Pass'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final discarded = c.state.discardPile.last;
    expect(
      find.textContaining(
        'Greedy bot took $upcard from the discard and discarded $discarded. ',
      ),
      findsOneWidget,
    );
    await _close(tester, c);
  });

  testWidgets('status says the opponent drew from the stock, not which card', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    await _playTurn(tester, c);
    final discarded = c.state.discardPile.last;
    expect(
      find.text(
        'Greedy bot drew from the stock and discarded $discarded. '
        'Your turn: draw a card.',
      ),
      findsOneWidget,
    );
    await _close(tester, c);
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
    final c = GameController(
      seats: [
        SeatInfo(name: 'You', kind: 'human', player: HumanPlayer()),
        SeatInfo(name: 'gemma-4-e2b', kind: 'llm', player: _TakingBot()),
      ],
      seed: 1,
      store: MemoryGameStore(),
    );
    await _show(tester, c, size: const Size(360, 640), textScale: 1.3);
    await _playTurn(tester, c);
    final status = find.textContaining('Your turn: draw a card.');
    expect(
      tester.renderObject<RenderParagraph>(status).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await _close(tester, c);
  });

  testWidgets('knock button appears only when legal', (tester) async {
    final (seed, replay) = await _knockPosition();
    final k = _controller(_ScriptedBot(), seed: seed, replay: replay);
    await _show(tester, k);
    final legal = legalActions(k.state);
    final knockCard = legal.whereType<Knock>().first.discard;
    final plain = legal
        .whereType<Discard>()
        .map((d) => d.card)
        .firstWhere((card) => !legal.contains(Knock(card)));

    await _tapCard(tester, plain);
    expect(find.text('Discard $plain'), findsOneWidget);
    expect(find.text('Knock'), findsNothing);
    expect(find.text('Big gin'), findsNothing);

    await _tapCard(tester, knockCard);
    expect(find.text('Discard $knockCard'), findsOneWidget);
    expect(find.text('Knock'), findsOneWidget);
    expect(find.text('Gin'), findsNothing);

    await tester.tap(find.text('Knock'));
    await tester.pump();
    await _confirmKnockSheet(tester);
    expect(k.state.phase, anyOf(Phase.handOver, Phase.gameOver));
    await _close(tester, k);
  });

  testWidgets('Discard keeps its place when a knock is possible', (
    tester,
  ) async {
    final (seed, replay) = await _knockPosition();
    final k = _controller(_ScriptedBot(), seed: seed, replay: replay);
    await _show(tester, k);
    final legal = legalActions(k.state);
    final knockCard = legal.whereType<Knock>().first.discard;
    final plain = legal
        .whereType<Discard>()
        .map((d) => d.card)
        .firstWhere(
          (card) =>
              !legal.contains(Knock(card)) && card != k.state.takenThisTurn,
        );

    await _tapCard(tester, plain);
    final without = tester.getRect(find.text('Discard $plain'));
    await _tapCard(tester, knockCard);
    expect(find.text('Knock'), findsOneWidget);
    final withKnock = tester.getRect(find.text('Discard $knockCard'));
    expect(withKnock.center, without.center);
    expect(
      tester.getRect(find.text('Knock')).center.dx,
      lessThan(withKnock.left),
    );
    await _close(tester, k);
  });

  testWidgets('Discard with a gin possible warns and waits for a choice', (
    tester,
  ) async {
    final (seed, replay) = await _ginPosition();
    final k = _controller(_ScriptedBot(), seed: seed, replay: replay);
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
    await _close(tester, k);
  });

  testWidgets('a gin card dropped on the discard pile warns first', (
    tester,
  ) async {
    final (seed, replay) = await _ginPosition();
    final k = _controller(_ScriptedBot(), seed: seed, replay: replay);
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
    await _close(tester, k);
  });

  testWidgets('Gin in the warning goes gin', (tester) async {
    final (seed, replay) = await _ginPosition();
    final k = _controller(_ScriptedBot(), seed: seed, replay: replay);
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
    await _close(tester, k);
  });

  testWidgets('Gin takes the pinned primary slot when gin is possible', (
    tester,
  ) async {
    final (seed, replay) = await _ginPosition();
    final k = _controller(_ScriptedBot(), seed: seed, replay: replay);
    await _show(tester, k);
    final legal = legalActions(k.state);
    final ginCard = legal.whereType<Gin>().first.discard;
    final plain = legal
        .whereType<Discard>()
        .map((d) => d.card)
        .firstWhere(
          (card) =>
              !legal.contains(Gin(card)) && card != k.state.takenThisTurn,
        );

    await _tapCard(tester, plain);
    final pinnedSlot = tester.getRect(
      find.ancestor(
        of: find.text('Discard $plain'),
        matching: find.byType(FilledButton),
      ),
    );

    await _tapCard(tester, ginCard);
    final gin = find.ancestor(
      of: find.text('Gin'),
      matching: find.byType(FilledButton),
    );
    final discard = find.ancestor(
      of: find.text('Discard $ginCard'),
      matching: find.byType(OutlinedButton),
    );
    expect(gin, findsOneWidget);
    expect(discard, findsOneWidget);
    expect(tester.getRect(gin), pinnedSlot);
    expect(
      tester.getRect(discard).center.dx,
      lessThan(tester.getRect(gin).left),
    );
    await _close(tester, k);
  });

  testWidgets('Gin button goes gin', (tester) async {
    final (seed, replay) = await _ginPosition();
    final k = _controller(_ScriptedBot(), seed: seed, replay: replay);
    await _show(tester, k);
    final ginCard = legalActions(k.state).whereType<Gin>().first.discard;

    await _tapCard(tester, ginCard);
    await tester.tap(find.text('Gin'));
    await tester.pumpAndSettle();
    expect(k.state.phase, anyOf(Phase.handOver, Phase.gameOver));
    expect(k.state.history.where((h) => h.seat == 0).last.action, Gin(ginCard));
    await _close(tester, k);
  });

  testWidgets('Discard with only a knock possible does not warn', (
    tester,
  ) async {
    final (seed, replay) = await _knockPosition();
    final k = _controller(_ScriptedBot(), seed: seed, replay: replay);
    await _show(tester, k);
    final knockCard = legalActions(k.state).whereType<Knock>().first.discard;

    await _tapCard(tester, knockCard);
    await tester.tap(find.text('Discard $knockCard'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      k.state.history.where((h) => h.seat == 0).last.action,
      Discard(knockCard),
    );
    await _close(tester, k);
  });

  testWidgets('taps while the AI thinks do nothing', (tester) async {
    final bot = _ScriptedBot()..gate = Completer();
    final c = _controller(bot);
    await _show(tester, c);
    // Two fast taps: only the first counts.
    await tester.tap(find.text('Pass'));
    await tester.tap(find.text('Pass'), warnIfMissed: false);
    await tester.pump();
    expect(c.state.history, hasLength(1));
    expect(c.thinkingSeat, 1);

    await tester.pump(const Duration(milliseconds: 1250));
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
    await _close(tester, c);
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
      await _close(tester, c);
    }
  });

  // Qwen3.5 0.8B always plays in score mode; Qwen3 0.6B follows the app.
  for (final (name, mode, live, shown) in [
    ('qwen3.5-0.8b', AnswerMode.jsonReason, true, true),
    ('qwen3-0.6b', AnswerMode.score, true, true),
    ('qwen3.5-0.8b', AnswerMode.jsonReason, false, false),
    ('qwen3-0.6b', AnswerMode.jsonReason, true, false),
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
      await _close(tester, c);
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
      await _close(tester, c);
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
    await _close(tester, c);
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
    c1.dispose();
    await _close(tester, c2);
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
    await _close(tester, c);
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
    await _close(tester, c);
  });

  testWidgets('Back to home pops the table', (tester) async {
    final c = _controller(_ScriptedBot());
    await _pushTable(tester, c);
    await _openMenu(tester);
    await tester.tap(find.text('Back to home'));
    await tester.pumpAndSettle();
    expect(find.byType(TableScreen), findsNothing);
    expect(find.text('home'), findsOneWidget);
    await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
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

  testWidgets('hand view shows melds above loose cards and the deadwood', (
    tester,
  ) async {
    final cards = Card.parseAll('6♠ 7♠ 8♠ K♥ K♦ K♣ 2♦ 3♦ 4♣ J♥');
    Card? tapped;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: HandView(cards: cards, onTap: (c) => tapped = c),
        ),
      ),
    );
    expect(find.text('Deadwood 19'), findsOneWidget);
    final loose = tester
        .widgetList<PlayingCard>(find.byType(PlayingCard))
        .where((p) => p.loose)
        .map((p) => p.card.toString());
    expect(loose, unorderedEquals(['2♦', '3♦', '4♣', 'J♥']));
    final meldTop = tester.getTopLeft(find.bySemanticsLabel('7♠')).dy;
    final looseTop = tester.getTopLeft(find.bySemanticsLabel('3♦')).dy;
    expect(meldTop, lessThan(looseTop));
    expect(find.text('Run'), findsOneWidget);
    expect(find.text('Set'), findsOneWidget);
    final runCaption = tester.getTopLeft(find.text('Run'));
    expect(runCaption.dy, greaterThan(meldTop));
    expect(runCaption.dy, lessThan(looseTop));
    expect(
      (runCaption.dx - tester.getTopLeft(find.bySemanticsLabel('6♠')).dx).abs(),
      lessThan(1),
    );

    await tester.tapAt(
      tester.getTopLeft(find.bySemanticsLabel('J♥')) + const Offset(4, 40),
    );
    expect(tapped, Card.parse('J♥'));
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
    await _close(tester, c);
  });

  testWidgets('Move, then a tap on another card puts the card after it', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final cards = _shown(tester).cards;
    final card = cards.first;
    final target = cards.last;
    await _tapCard(tester, card);
    expect(find.text('Move'), findsOneWidget);
    await tester.tap(find.text('Move'));
    await tester.pump();
    expect(find.text('Tap the card that $card should follow.'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Start a new group'), findsOneWidget);

    await _tapCard(tester, target);
    expect(_after(tester, target), card);
    expect(find.text('Cancel'), findsNothing);
    expect(find.textContaining('should follow'), findsNothing);
    expect(c.state.history, isEmpty);
    await _close(tester, c);
  });

  testWidgets('Start a new group and Cancel', (tester) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final card = _shown(tester).cards.first;
    final before = _shown(tester);

    await _tapCard(tester, card);
    await tester.tap(find.text('Move'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(_shown(tester), before);
    expect(find.text('Cancel'), findsNothing);
    expect(find.textContaining('should follow'), findsNothing);

    await tester.tap(find.text('Move'));
    await tester.pump();
    await tester.tap(find.text('Start a new group'));
    await tester.pump();
    expect(_shown(tester).groups.last, [card]);
    expect(find.text('Start a new group'), findsNothing);
    await _close(tester, c);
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
    await _close(tester, c);
  });

  testWidgets('a drop on the discard pile in the draw phase changes nothing', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    final before = c.state;
    final shown = _shown(tester);
    final card = shown.cards.first;
    await _dragCardTo(tester, card, tester.getCenter(_discardPile));
    await tester.pump(const Duration(seconds: 1));
    expect(c.state, same(before));
    expect(_shown(tester), shown);
    expect(find.bySemanticsLabel('$card'), findsOneWidget);
    await _close(tester, c);
  });

  testWidgets('the card taken this turn stays: no discard, by tap or drop', (
    tester,
  ) async {
    final c = _controller(_ScriptedBot());
    await _show(tester, c);
    final upcard = c.state.discardPile.last;
    await tester.tap(find.text('Take $upcard'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final before = c.state;

    await _dragCardTo(tester, upcard, tester.getCenter(_discardPile));
    await tester.pump(const Duration(seconds: 1));
    expect(c.state, same(before));
    expect(find.bySemanticsLabel('$upcard'), findsOneWidget);

    await _tapCard(tester, upcard);
    final keep = find.widgetWithText(OutlinedButton, 'Keep it this turn');
    expect(keep, findsOneWidget);
    expect(tester.widget<OutlinedButton>(keep).onPressed, isNull);
    expect(find.text('Discard $upcard'), findsNothing);
    await _close(tester, c);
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
    await _close(tester, c);
  });

  testWidgets('Sort · 2 ways switches the grouping and the deadwood follows', (
    tester,
  ) async {
    final seed = _twoWaysSeed();
    final c = _controller(_ScriptedBot(), seed: seed);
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
    await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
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
    c1.dispose();
    await _close(tester, c2);
  });

  testWidgets('a new hand while a card is selected starts sorted', (
    tester,
  ) async {
    final (seed, replay) = await _knockPosition();
    final c = _controller(_ScriptedBot(), seed: seed, replay: replay);
    await _show(tester, c);
    final knock = legalActions(c.state).whereType<Knock>().first;
    final other = _shown(tester).cards.firstWhere((x) => x != knock.discard);
    await _tapCard(tester, other);
    await tester.tap(find.text('Move'));
    await tester.pump();
    await _tapCard(tester, knock.discard);
    await _tapCard(tester, other);
    expect(find.text('Move'), findsOneWidget);

    c.act(knock);
    await tester.pump();
    final handNo = c.state.handNo;
    await c.nextHand();
    await tester.pump();
    expect(c.state.handNo, handNo + 1);
    expect(_shown(tester), HandArrangement.sorted(c.state.hands[0]));
    expect(find.text('Move'), findsNothing);
    for (final card in _shown(tester).cards) {
      expect(find.bySemanticsLabel('$card'), findsOneWidget);
    }
    expect(find.byType(ArrangedHand).evaluate().length, 1);
    await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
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
      await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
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
    await _close(tester, c);
  });
}
