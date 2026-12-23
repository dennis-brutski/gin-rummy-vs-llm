import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_app/src/game/pacing.dart';
import 'package:gin_app/src/game/table_insights.dart';
import 'package:gin_app/src/models/hand_guess_net.dart';
import 'package:gin_app/src/models/neural_bot.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_app/src/ui/arranged_hand.dart';
import 'package:gin_app/src/ui/rules_screen.dart';
import 'package:gin_app/src/ui/seat_header.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'support/fake_look_ahead.dart';
import 'support/fake_pacing.dart';
import 'support/fixed_net.dart';
import 'support/phone_view.dart';
import 'support/positions.dart';
import 'support/scripted_players.dart';
import 'support/seats.dart';

import 'package:material_ui/material_ui.dart' hide Action, Card;

/// You against [bot], who moves without waits; disposed after the test.
GameController _controller(
  Player bot, {
  int seed = 1,
  List<String> replay = const [],
  String id = 'greedy',
  Pacing pacing = const InstantPacing(),
}) {
  final c = GameController(
    seats: [humanSeat(), seatOf(id, bot)],
    seed: seed,
    store: MemoryGameStore(),
    replay: replay,
    pacing: pacing,
  );
  addTearDown(c.dispose);
  return c;
}

/// [_controller] at [position].
GameController _at(Position position) => _controller(
  ScriptedPlayer(),
  seed: position.seed,
  replay: position.actions,
);

/// Shows the table for [c] with [settings], or with those of [insights] when
/// they are given.
Future<void> _show(
  WidgetTester tester,
  GameController c, {
  Settings? settings,
  TableInsights? insights,
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  setPhoneView(tester, size: size);
  await pumpThemed(
    tester,
    TableScreen(
      controller: c,
      settings: settings ?? insights?.settings ?? Settings(),
      insights: insights,
    ),
    textScale: textScale,
  );
  await tester.pump();
}

/// The insights for [c] over fakes; disposed after the test.
TableInsights _insights(
  GameController c,
  Settings settings, {
  Future<NetWeights> Function() guessWeights = loadGuessWeights,
  NetPlayer Function()? neuralBot,
  FakeLookAhead? lookAhead,
}) {
  final i = TableInsights(
    controller: c,
    settings: settings,
    guessWeights: guessWeights,
    neuralBot: neuralBot ?? FixedNet({}).call,
    lookAhead: (lookAhead ?? FakeLookAhead()).call,
  );
  addTearDown(i.dispose);
  return i;
}

/// Pushes the table over a `home` text, as the app does.
Future<void> _pushTable(
  WidgetTester tester,
  GameController c, {
  VoidCallback? onNewGame,
}) async {
  setPhoneView(tester);
  final nav = GlobalKey<NavigatorState>();
  await pumpThemed(tester, const Text('home'), navigatorKey: nav);
  unawaited(
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => TableScreen(
          controller: c,
          settings: Settings(),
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer.takingDiscards(), id: 'gemma-4-e2b');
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
    final bot = GatedPlayer(ScriptedPlayer(), gate: Completer());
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
    expect(find.text('Your opponent is thinking'), findsOneWidget);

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
    expect(find.text('Your opponent is thinking'), findsNothing);
    expect(c.humanLegal, isNotEmpty);
  });

  testWidgets('a bot that answers at once shows no thinking bar', (
    tester,
  ) async {
    final bot = GatedPlayer(ScriptedPlayer(), gate: Completer());
    final pacing = SteppedPacing();
    final c = _controller(bot, pacing: pacing);
    await _show(tester, c);
    await tester.tap(find.text('Pass'));
    final bar = find.text('Your opponent is thinking');
    pacing
      ..tick()
      ..tick();
    await tester.pump();
    expect(bar, findsNothing);
    pacing.tick();
    await tester.pump();
    expect(bar, findsOneWidget);
    bot.gate!.complete();
    await tester.pump();
  });

  testWidgets('reason hidden unless showReasoningLive', (tester) async {
    for (final live in [false, true]) {
      final c = _controller(ScriptedPlayer(reason: 'Keeping my spades'));
      await _show(tester, c, settings: Settings(showReasoningLive: live));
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
    ('greedy', AnswerMode.score, true, false),
  ]) {
    testWidgets('the table says $name plays without reasons: $shown '
        '(app mode ${mode.wire}, live $live)', (tester) async {
      final c = _controller(ScriptedPlayer(), id: name);
      await _show(
        tester,
        c,
        settings: Settings(showReasoningLive: live, mode: mode),
      );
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
      final c = _controller(ScriptedPlayer(), id: name);
      await _show(
        tester,
        c,
        settings: Settings(showReasoningLive: live, mode: mode),
      );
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

  testWidgets('settings changed while the table is open apply at once', (
    tester,
  ) async {
    final c = _controller(ScriptedPlayer(), id: 'gemma-4-e2b');
    final settings = Settings();
    await _show(tester, c, settings: settings);
    final note = find.text('This model plays without reasons.');
    settings.mode = AnswerMode.score;
    await tester.pump();
    expect(note, findsNothing);
    settings.showReasoningLive = true;
    await tester.pump();
    expect(note, findsOneWidget);
    settings.mode = AnswerMode.jsonReason;
    await tester.pump();
    expect(note, findsNothing);
  });

  testWidgets('other settings take the place of the old ones', (tester) async {
    final c = _controller(ScriptedPlayer(reason: 'Keeping my spades'));
    final old = Settings();
    await _show(tester, c, settings: old);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    final settings = Settings();
    await _show(tester, c, settings: settings);
    settings.showReasoningLive = true;
    await tester.pump();
    expect(find.textContaining('Keeping my spades'), findsOneWidget);
  });

  testWidgets('fits 360x640 at text scale 1.3', (tester) async {
    final c = _controller(ScriptedPlayer());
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
    final c1 = _controller(ScriptedPlayer());
    await _show(tester, c1);
    final c2 = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
    await _pushTable(tester, c);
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    await pumpThemed(
      tester,
      const Scaffold(
        body: SeatHeader(
          name: 'Greedy bot',
          score: 0,
          cards: 10,
          thinking: Duration(milliseconds: 1200),
        ),
      ),
    );
    expect(find.text('Thinking 1.2s'), findsOneWidget);
    expect(find.bySemanticsLabel('Face-down card'), findsNothing);
    await pumpThemed(
      tester,
      const Scaffold(body: SeatHeader(name: 'Greedy bot', score: 0, cards: 10)),
    );
    expect(find.bySemanticsLabel('Face-down card'), findsNWidgets(10));
  });

  testWidgets('thinking chip shows three dots', (tester) async {
    await pumpThemed(
      tester,
      const Scaffold(
        body: SeatHeader(
          name: 'Greedy bot',
          score: 0,
          thinking: Duration(milliseconds: 1200),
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer(), seed: twoWaysSeed);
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
    final bot = GatedPlayer(ScriptedPlayer(), gate: Completer());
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
    final bot = GatedPlayer(ScriptedPlayer(), gate: Completer());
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
    final c1 = _controller(ScriptedPlayer());
    await _show(tester, c1);
    final cards = _shown(tester).cards;
    await _tapCard(tester, cards.first);
    await tester.tap(find.text('Move'));
    await tester.pump();
    await _tapCard(tester, cards.last);
    await _tapCard(tester, cards[3]);
    expect(find.text('Move'), findsOneWidget);

    final c2 = _controller(ScriptedPlayer(), seed: 2);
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer.takingDiscards());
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
      final c = _controller(ScriptedPlayer(reason: 'Keeping my spades'));
      await _show(tester, c, settings: Settings(showReasoningLive: live));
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
    final c = _controller(ScriptedPlayer());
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
    final c = _controller(ScriptedPlayer(), replay: const ['pass']);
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
    final c = _controller(ScriptedPlayer());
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
      final c = _controller(ScriptedPlayer());
      await _show(
        tester,
        c,
        insights: _insights(
          c,
          Settings(showGuess: true),
          guessWeights: () async => net,
        ),
      );
      await tester.pump();
      expectGuesses(tester, c, net);

      await tester.tap(find.text('Pass'));
      await tester.pump();
      await tester.tap(_stock);
      await tester.pump();
      expect(c.state.hands[0], hasLength(11));
      expectGuesses(tester, c, net);
    });

    /// Lets the table's own insights read the app's weights, outside the fake
    /// clock of the test.
    Future<void> load(WidgetTester tester) async {
      await tester.runAsync(pumpEventQueue);
      await tester.pump();
    }

    testWidgets("the table's own insights follow its game and settings", (
      tester,
    ) async {
      final net = await weights(tester);
      final settings = Settings();
      final c1 = _controller(ScriptedPlayer());
      await _show(tester, c1, settings: settings);
      await load(tester);
      expect(chips, findsNothing);
      settings.showGuess = true;
      await load(tester);
      expectGuesses(tester, c1, net);

      final c2 = _controller(ScriptedPlayer(), seed: 2);
      await _show(tester, c2, settings: settings);
      await load(tester);
      expectGuesses(tester, c2, net);
      settings.showGuess = false;
      await tester.pump();
      expect(chips, findsNothing);
    });

    testWidgets("the table's own insights follow other settings", (
      tester,
    ) async {
      final net = await weights(tester);
      final c = _controller(ScriptedPlayer());
      final old = Settings();
      await _show(tester, c, settings: old);
      final settings = Settings();
      await _show(tester, c, settings: settings);
      settings.showGuess = true;
      await load(tester);
      expectGuesses(tester, c, net);

      settings.showGuess = false;
      old.showGuess = true;
      await load(tester);
      expect(chips, findsNothing);
    });
  });

  group("the Neural bot's chances", () {
    /// Insights with the setting on, over a network with these [chances].
    TableInsights scored(GameController c, Map<Action, double> chances) =>
        _insights(
          c,
          Settings(showNeuralMoves: true),
          neuralBot: FixedNet(chances).call,
        );

    final tableChips = find.byKey(const ValueKey('table-move-chance'));
    final handChips = find.byKey(const ValueKey('arranged-hand-move-chance'));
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

    testWidgets("the upcard: chips on the stock and the pile; the Neural "
        "bot's move filled", (tester) async {
      final c = _controller(ScriptedPlayer());
      await _show(
        tester,
        c,
        insights: scored(c, {
          const PassUpcard(): 0.38,
          TakeUpcard(c.state.discardPile.last): 0.62,
        }),
      );
      expect(c.humanLegal, hasLength(2));
      expect(textIn(tester, chipIn(_stock)), '38%');
      expect(textIn(tester, chipIn(_discardPile)), '62%');
      expect(filled(tester, chipIn(_stock)), isFalse);
      expect(filled(tester, chipIn(_discardPile)), isTrue);
      expect(handChips, findsNothing);
      expect(tester.getSemantics(_stock).value, 'Neural bot 38%');
      expect(
        tester.getSemantics(_discardPile).value,
        "Neural bot 62%, Neural bot's move",
      );
    });

    testWidgets('the draw: chips on the stock and the pile', (tester) async {
      final c = _controller(ScriptedPlayer());
      await _show(
        tester,
        c,
        insights: scored(c, {
          const DrawStock(): 0.2,
          // Any card: the network has one output for taking.
          TakeDiscard(c.state.discardPile.last): 0.8,
        }),
      );
      await _playTurn(tester, c);
      await tester.pump();
      expect(c.humanLegal.whereType<DrawStock>(), hasLength(1));
      expect(c.humanLegal.whereType<TakeDiscard>(), hasLength(1));
      expect(textIn(tester, chipIn(_stock)), '20%');
      expect(textIn(tester, chipIn(_discardPile)), '80%');
      expect(filled(tester, chipIn(_discardPile)), isTrue);
      expect(filled(tester, chipIn(_stock)), isFalse);
    });

    testWidgets('the discard: one chip per hand card; the Knock button shows '
        "its chance; the Neural bot's knock marks its card", (tester) async {
      final k = _at(knockPosition);
      final hand = k.state.hands[0];
      final knock = legalActions(k.state).whereType<Knock>().first;
      final other = hand.firstWhere((card) => card != knock.discard);
      await _show(
        tester,
        k,
        insights: scored(k, {
          knock: 0.6,
          Discard(knock.discard): 0.1,
          Discard(other): 0.3,
        }),
      );
      expect(handChips, findsNWidgets(hand.length));
      expect(tableChips, findsNothing);
      for (final card in hand) {
        expect(
          textIn(tester, handChipOf(card)),
          card == knock.discard
              ? '10%'
              : card == other
              ? '30%'
              : '<1%',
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
      expect(textIn(tester, chipIn(button)), '60%');
      expect(filled(tester, chipIn(button)), isTrue);
    });

    testWidgets('a line says what the numbers are; the chances to win take '
        'their place, and the piles stay in place', (tester) async {
      final gate = Completer<void>();
      final c = _controller(GatedPlayer(ScriptedPlayer(), gate: gate));
      final look = FakeLookAhead();
      final take = TakeUpcard(c.state.discardPile.last);
      await _show(
        tester,
        c,
        insights: _insights(
          c,
          Settings(showNeuralMoves: true),
          neuralBot: FixedNet({const PassUpcard(): 0.9, take: 0.1}).call,
          lookAhead: look,
        ),
      );
      final spinner = find.byType(CircularProgressIndicator);
      expect(find.text('Quick guess · still thinking…'), findsOneWidget);
      expect(spinner, findsOneWidget);
      expect(filled(tester, chipIn(_stock)), isTrue);
      final stock = tester.getRect(_stock);

      look.answer(take, {const PassUpcard(): 0.41, take: 0.47});
      await tester.pump();
      await tester.pump();
      expect(find.text('Your chance to win the game'), findsOneWidget);
      expect(spinner, findsNothing);
      expect(textIn(tester, chipIn(_stock)), '41%');
      expect(textIn(tester, chipIn(_discardPile)), '47%');
      expect(filled(tester, chipIn(_stock)), isFalse);
      expect(filled(tester, chipIn(_discardPile)), isTrue);
      expect(tester.getRect(_stock).height, stock.height);

      await tester.tap(find.text('Pass'));
      await tester.pump();
      expect(find.textContaining('chance'), findsNothing);
      expect(tester.getRect(_stock).height, stock.height);
      gate.complete();
      await tester.pump();
    });

    testWidgets("the table's own insights ask the app's Neural bot", (
      tester,
    ) async {
      await tester.runAsync(loadNeuralWeights);
      final c = _controller(ScriptedPlayer());
      final settings = Settings();
      await _show(tester, c, settings: settings);
      expect(tableChips, findsNothing);
      settings.showNeuralMoves = true;
      await tester.pump();
      final move = newNeuralPlayer()
          .decideNow(viewFor(c.state, 0), c.humanLegal)
          .action;
      expect(filled(tester, chipIn(_stock)), move is PassUpcard);
      expect(filled(tester, chipIn(_discardPile)), move is TakeUpcard);
    });
  });
}
