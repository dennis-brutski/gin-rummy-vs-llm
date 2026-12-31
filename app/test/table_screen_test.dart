import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_arrangement.dart';
import 'package:gin_app/src/game/pacing.dart';
import 'package:gin_app/src/game/table_insights.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/net_asset.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_app/src/ui/arranged_hand.dart';
import 'package:gin_app/src/ui/rules_screen.dart';
import 'package:gin_app/src/ui/seat_header.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_app/src/ui/table_side_column.dart';
import 'package:gin_app/src/ui/taken_cards.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

import 'support/fake_look_ahead.dart';
import 'support/fake_pacing.dart';
import 'support/fake_review_run.dart';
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
  String id = 'level1',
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
  EdgeInsets insets = EdgeInsets.zero,
  double textScale = 1,
}) async {
  setPhoneView(tester, size: size, insets: insets);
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
  Future<NetWeights> Function()? guessWeights,
  NetPlayer Function()? level1Bot,
  FakeLookAhead? lookAhead,
}) {
  final i = TableInsights(
    controller: c,
    settings: settings,
    guessWeights: guessWeights ?? NetAsset.handGuess.load,
    level1Bot: level1Bot ?? FixedNet({}).call,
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
    final c = _controller(ScriptedPlayer.takingDiscards(), id: 'chatty-2b');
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

  // Terse 0.8B always plays in score mode; Chatty 2B follows the app.
  for (final (name, mode, live, shown) in [
    ('terse-0.8b', AnswerMode.jsonReason, true, true),
    ('chatty-2b', AnswerMode.score, true, true),
    ('terse-0.8b', AnswerMode.jsonReason, false, false),
    ('chatty-2b', AnswerMode.jsonReason, true, false),
    ('level1', AnswerMode.score, true, false),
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
    final c = _controller(ScriptedPlayer(), id: 'chatty-2b');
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
    expect(find.text('Hand 1 vs Level 1 bot'), findsOneWidget);
    expect(find.text('You 0, Level 1 bot 0 · game to 100'), findsOneWidget);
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
    final name = tester.getRect(find.text('Level 1 bot'));
    expect(tester.getRect(backs.first).left, greaterThan(name.left));
  });

  testWidgets('the thinking chip takes the place of the opponent cards', (
    tester,
  ) async {
    await pumpThemed(
      tester,
      const Scaffold(
        body: SeatHeader(
          name: 'Level 1 bot',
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
      const Scaffold(
        body: SeatHeader(name: 'Level 1 bot', score: 0, cards: 10),
      ),
    );
    expect(find.bySemanticsLabel('Face-down card'), findsNWidgets(10));
  });

  testWidgets('thinking chip shows three dots', (tester) async {
    await pumpThemed(
      tester,
      const Scaffold(
        body: SeatHeader(
          name: 'Level 1 bot',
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
        '4. Level 1 bot: Drew from the stock, discarded $theirs',
      ),
      find.bySemanticsLabel('3. You: Drew from the stock, discarded $mine'),
      find.bySemanticsLabel('2. Level 1 bot: Passed on the upcard $upcard'),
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
        '4. Level 1 bot: Took $taken from the discard, discarded $discarded',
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
          matching: find.text("Newest first · Level 1 bot's reasons shown"),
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
      find.bySemanticsLabel('2. Level 1 bot: Passed on the upcard $upcard'),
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
      find.bySemanticsLabel('2. Level 1 bot: Passed on the upcard $upcard'),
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
        (await tester.runAsync(NetAsset.handGuess.load))!;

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
        final percent = '${(chances[card]! * 100).round()}%';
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
      final c = _controller(ScriptedPlayer());
      await _show(tester, c, settings: settings);
      await load(tester);
      expect(chips, findsNothing);
      settings.showGuess = true;
      await load(tester);
      expectGuesses(tester, c, net);

      await tester.tap(find.text('Pass'));
      await tester.pump();
      expect(c.state.history, isNotEmpty);
      expectGuesses(tester, c, net);
      settings.showGuess = false;
      await tester.pump();
      expect(chips, findsNothing);
    });
  });

  group("the Level 1 bot's chances", () {
    /// Insights with the setting on, over a network with these [chances].
    TableInsights scored(GameController c, Map<Action, double> chances) =>
        _insights(
          c,
          Settings(showNeuralMoves: true),
          level1Bot: FixedNet(chances).call,
        );

    final tableChips = find.byKey(const ValueKey('table-move-chance'));
    final handChips = find.byKey(const ValueKey('arranged-hand-move-chance'));
    Finder chipIn(Finder of) => find.descendant(of: of, matching: tableChips);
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

    testWidgets("the upcard: chips on the stock and the pile; the Level 1 "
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
      expect(tester.getSemantics(_stock).value, 'Level 1 bot 38%');
      expect(
        tester.getSemantics(_discardPile).value,
        "Level 1 bot 62%, Level 1 bot's move",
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
        "its chance; the Level 1 bot's knock marks its card", (tester) async {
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
          level1Bot: FixedNet({const PassUpcard(): 0.9, take: 0.1}).call,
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

    testWidgets('the review of a hand waits while the thinking bot looks at '
        'your moves, and no longer once the table is left', (tester) async {
      final look = FakeLookAhead();
      final runs = <FakeReviewRun>[];
      final reviewer = fakeReviewer(runs: runs);
      addTearDown(reviewer.dispose);
      final c = _controller(ScriptedPlayer());
      Future<void> show(TableInsights insights) => pumpThemed(
        tester,
        TableScreen(
          key: ObjectKey(insights),
          controller: c,
          settings: insights.settings,
          insights: insights,
          reviewer: reviewer,
        ),
      );
      final game = SavedGame(
        seed: greedyGame.seed,
        players: ['human', 'level1'],
        actions: greedyGame.actions,
      );
      TableInsights looking() =>
          _insights(c, Settings(showNeuralMoves: true), lookAhead: look);

      await show(looking());
      reviewer.add(game, handNo: 1);
      await tester.pump();
      expect(runs, isEmpty);
      look.answer(const PassUpcard());
      await tester.pump();
      await tester.pump();
      expect(runs.single.asked, hasLength(1));

      // Another table, which is left while the bot still looks.
      await show(looking());
      runs.single.answer();
      await tester.pump();
      reviewer.add(game, handNo: 2);
      await tester.pump();
      expect(runs, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(runs, hasLength(2));
    });

    testWidgets("the table's own insights ask the app's Level 1 bot", (
      tester,
    ) async {
      await tester.runAsync(NetAsset.net512.load);
      final c = _controller(ScriptedPlayer());
      final settings = Settings();
      await _show(tester, c, settings: settings);
      expect(tableChips, findsNothing);
      settings.showNeuralMoves = true;
      await tester.pump();
      final move = newLevel1Player()
          .decideNow(viewFor(c.state, 0), c.humanLegal)
          .action;
      expect(filled(tester, chipIn(_stock)), move is PassUpcard);
      expect(filled(tester, chipIn(_discardPile)), move is TakeUpcard);
    });
  });

  group('the cards the opponent took', () {
    /// The opponent took the 9♦, the J♣ and the 8♣ and threw the J♣ again.
    final threeTaken = Position(
      5,
      'pass; take upcard 9♦; discard 2♥; draw stock; discard J♣; '
      'take discard J♣; discard Q♥; draw stock; discard 8♣; '
      'take discard 8♣; discard J♣; draw stock',
    );

    /// The opponent took eight cards, two of them tens.
    final eightTaken = Position(
      2,
      'pass; take upcard K♠; discard 8♣; draw stock; discard 10♠; '
      'take discard 10♠; discard 2♠; draw stock; discard 5♣; '
      'take discard 5♣; discard 9♦; draw stock; discard 8♦; '
      'take discard 8♦; discard K♠; draw stock; discard 10♥; '
      'take discard 10♥; discard 7♦; draw stock; discard 9♠; '
      'take discard 9♠; discard J♠; draw stock; discard 3♠; '
      'take discard 3♠; discard 8♦; draw stock; discard 2♥; '
      'take discard 2♥; discard A♥; draw stock',
    );
    const eight = ['K♠', '10♠', '5♣', '8♦', '10♥', '9♠', '3♠', '2♥'];

    Finder small(String card) => find.byKey(ValueKey('taken-$card'));
    final line = find.byType(TakenCards);
    final deadwood = find.textContaining('Deadwood', findRichText: true);

    double opacityOf(WidgetTester tester, String card) => tester
        .widget<Opacity>(
          find.ancestor(of: small(card), matching: find.byType(Opacity)).first,
        )
        .opacity;

    for (final (name, size, insets) in [
      ('portrait', const Size(390, 844), EdgeInsets.zero),
      ('landscape', landscapePhone, landscapeInsets),
    ]) {
      testWidgets('are not shown while the setting is off, $name', (
        tester,
      ) async {
        await _show(tester, _at(threeTaken), size: size, insets: insets);
        expect(line, findsNothing);
        expect(find.text('Took'), findsNothing);
      });

      testWidgets('start with "nothing yet", and the first one moves nothing, '
          '$name', (tester) async {
        await loadAppFonts(tester);
        // Nothing taken yet, and as long a status before the take as after.
        final position = ginPosition.back(1);
        final c = _controller(
          ScriptedPlayer.takingDiscards(),
          seed: position.seed,
          replay: position.actions,
        );
        await _show(
          tester,
          c,
          settings: Settings(showTakenCards: true),
          size: size,
          insets: insets,
        );
        expect(find.text('Took'), findsOneWidget);
        expect(find.text('nothing yet'), findsOneWidget);
        expect(
          find.bySemanticsLabel('Opponent took: nothing yet'),
          findsOneWidget,
        );
        List<Rect> places() => [
          for (final f in [line, _stock, _discardPile]) tester.getRect(f),
          tester.getRect(find.byType(ArrangedHand)),
          // Its number changes, and with it its width.
          tester.getTopLeft(deadwood) & Size.zero,
        ];
        final before = places();

        await tester.tap(_stock);
        await tester.pump();
        final card = c.state.hands[0].first;
        await _tapCard(tester, card);
        await tester.tap(find.text('Discard $card'));
        await tester.pumpAndSettle();
        expect(small('$card'), findsOneWidget);
        expect(find.text('nothing yet'), findsNothing);
        expect(places(), before);
      });

      testWidgets('are in the order taken, one thrown again is faded, $name', (
        tester,
      ) async {
        await loadAppFonts(tester);
        final settings = Settings();
        await _show(
          tester,
          _at(threeTaken),
          settings: settings,
          size: size,
          insets: insets,
        );
        settings.showTakenCards = true;
        await tester.pump();
        final took = tester.getRect(find.text('Took'));
        final cards = [
          for (final card in ['9♦', 'J♣', '8♣']) tester.getRect(small(card)),
        ];
        expect(cards[0].left, closeTo(took.right + 8, 0.01));
        expect(cards[1].left, closeTo(cards[0].right + 4, 0.01));
        expect(cards[2].left, closeTo(cards[1].right + 4, 0.01));
        for (final r in cards) {
          expect(r.width, greaterThanOrEqualTo(34));
          expect(r.height, greaterThanOrEqualTo(26));
          expect(r.top, cards[0].top);
        }
        expect(
          [
            for (final card in ['9♦', 'J♣', '8♣']) opacityOf(tester, card),
          ],
          [1, 0.4, 1],
        );
        final label = find.bySemanticsLabel(
          'Opponent took: 9 of diamonds; jack of clubs, discarded again; '
          '8 of clubs',
        );
        expect(label, findsOneWidget);
        expect(tester.getSemantics(label), isNot(isSemantics(isButton: true)));
      });
    }

    testWidgets('are 8 below the title and above the note in portrait', (
      tester,
    ) async {
      final c = _controller(ScriptedPlayer(), id: 'terse-0.8b');
      await _show(
        tester,
        c,
        settings: Settings(showReasoningLive: true, showTakenCards: true),
      );
      final r = tester.getRect(line);
      final title = tester.getRect(find.byType(SeatTitle));
      expect(r.top, closeTo(title.bottom + 8, 0.01));
      final note = find.text('This model plays without reasons.');
      expect(tester.getRect(note).top, greaterThanOrEqualTo(r.bottom));
      expect(
        find.descendant(of: find.byType(SeatHeader), matching: line),
        findsOneWidget,
      );
    });

    testWidgets('are at the top of the left column in landscape', (
      tester,
    ) async {
      final c = _controller(ScriptedPlayer(), id: 'terse-0.8b');
      await _show(
        tester,
        c,
        settings: Settings(showReasoningLive: true, showTakenCards: true),
        size: landscapePhone,
        insets: landscapeInsets,
      );
      final r = tester.getRect(line);
      final column = tester.getRect(find.byType(TableSideColumn));
      expect(r.topLeft, column.topLeft);
      final status = tester.getRect(
        find.text('Your turn: take the upcard or pass.'),
      );
      final note = find.text('This model plays without reasons.');
      expect(status.top, greaterThan(r.bottom));
      expect(tester.getRect(note).top, greaterThan(status.bottom));
      expect(
        tester.getRect(deadwood).top,
        greaterThan(tester.getRect(note).bottom),
      );
    });

    for (final (size, insets) in [
      (const Size(640, 360), const EdgeInsets.only(bottom: 20)),
      (const Size(390, 844), EdgeInsets.zero),
    ]) {
      testWidgets('eight go on in a second line on '
          '${size.width.round()}x${size.height.round()}, text scale 1.3', (
        tester,
      ) async {
        await loadAppFonts(tester);
        final position = eightTaken;
        final c = _controller(
          ScriptedPlayer(),
          seed: position.seed,
          replay: position.actions,
          id: 'terse-0.8b',
        );
        await _show(
          tester,
          c,
          settings: Settings(showReasoningLive: true, showTakenCards: true),
          size: size,
          insets: insets,
          textScale: 1.3,
        );
        expect(tester.takeException(), isNull);
        for (final card in eight) {
          expectOnScreen(tester, small(card), within: line);
          expect(tester.getSize(small(card)).width, greaterThanOrEqualTo(34));
          expect(tester.getSize(small(card)).height, greaterThanOrEqualTo(26));
        }
        expect({
          for (final card in eight) tester.getRect(small(card)).top,
        }, hasLength(2));
        expectOnScreen(tester, deadwood);
        expect(
          tester.getRect(deadwood).top,
          greaterThan(tester.getRect(line).bottom),
        );
        expectOnScreen(tester, find.textContaining('Your turn'));
        expect(tester.getSize(_stock).height, greaterThan(44));
      });
    }

    for (final (size, textScale, pile) in [
      (const Size(360, 640), 1.0, 44),
      // Little is left there: the piles give way.
      (const Size(360, 640), 1.3, 24),
      (const Size(360, 740), 1.0, 44),
      (const Size(360, 740), 1.3, 44),
    ]) {
      testWidgets('eight and the note are all visible on '
          '${size.width.round()}x${size.height.round()}, '
          'text scale $textScale', (tester) async {
        await loadAppFonts(tester);
        final c = _controller(
          ScriptedPlayer(),
          seed: eightTaken.seed,
          replay: eightTaken.actions,
          id: 'terse-0.8b',
        );
        await _show(
          tester,
          c,
          settings: Settings(showReasoningLive: true, showTakenCards: true),
          size: size,
          textScale: textScale,
        );
        expect(tester.takeException(), isNull);
        final scroll = find.ancestor(
          of: line,
          matching: find.byType(SingleChildScrollView),
        );
        for (final card in eight) {
          expectOnScreen(tester, small(card), within: scroll);
        }
        final note = find.text('This model plays without reasons.');
        expectOnScreen(tester, note, within: find.byType(SeatHeader));
        expect(
          tester.getRect(note).top,
          greaterThanOrEqualTo(tester.getRect(scroll).bottom),
        );
        final status = find.textContaining('Your turn');
        expectOnScreen(tester, status);
        expect(
          tester.renderObject<RenderParagraph>(status).didExceedMaxLines,
          isFalse,
        );
        expect(tester.getSize(_stock).height, greaterThanOrEqualTo(pile));
      });
    }

    for (final (size, textScale, allFit) in [
      (const Size(360, 640), 1.0, true),
      // Not even with the smallest piles: a scrollbar says there is more.
      (const Size(360, 640), 1.3, false),
      (const Size(360, 740), 1.0, true),
      (const Size(360, 740), 1.3, true),
    ]) {
      testWidgets('eight leave a long status and the note whole on '
          '${size.width.round()}x${size.height.round()}, '
          'text scale $textScale', (tester) async {
        await loadAppFonts(tester);
        // The status says what the opponent did, and that it is your turn.
        final position = eightTaken.back(1);
        final c = _controller(
          ScriptedPlayer(),
          seed: position.seed,
          replay: position.actions,
          id: 'terse-0.8b',
        );
        await _show(
          tester,
          c,
          settings: Settings(showReasoningLive: true, showTakenCards: true),
          size: size,
          textScale: textScale,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final status = find.textContaining('. Your turn: draw a card.');
        expectOnScreen(tester, status);
        expect(
          tester.renderObject<RenderParagraph>(status).didExceedMaxLines,
          isFalse,
        );
        final header = find.byType(SeatHeader);
        expectOnScreen(
          tester,
          find.text('This model plays without reasons.'),
          within: header,
        );
        expect(tester.getSize(_stock).height, greaterThanOrEqualTo(44));

        final scroll = find.ancestor(
          of: line,
          matching: find.byType(SingleChildScrollView),
        );
        final bar = find.ancestor(
          of: scroll,
          matching: find.byType(RawScrollbar),
        );
        final paintsThumb = paints
          ..something(
            (method, arguments) =>
                method == #drawRRect &&
                (arguments[1] as Paint).color.toARGB32() ==
                    AppColors.teal.toARGB32(),
          );
        if (allFit) {
          for (final card in eight) {
            expectOnScreen(tester, small(card), within: scroll);
          }
          expect(bar, isNot(paintsThumb));
        } else {
          expect(bar, paintsThumb);
          await tester.ensureVisible(small('2♥'));
          await tester.pump();
          expectOnScreen(tester, small('2♥'), within: scroll);
        }
      });
    }

    testWidgets('one line of eight shows even on 320x568', (tester) async {
      await loadAppFonts(tester);
      final position = eightTaken.back(1);
      await _show(
        tester,
        _controller(
          ScriptedPlayer(),
          seed: position.seed,
          replay: position.actions,
          id: 'terse-0.8b',
        ),
        settings: Settings(showReasoningLive: true, showTakenCards: true),
        size: const Size(320, 568),
      );
      expect(tester.takeException(), isNull);
      final scroll = find.ancestor(
        of: line,
        matching: find.byType(SingleChildScrollView),
      );
      expectOnScreen(tester, small('K♠'), within: scroll);
      expect(tester.getSize(_stock).height, greaterThanOrEqualTo(24));
    });

    testWidgets('a long reason keeps one line below them where the height is '
        'short, and has two where it is not', (tester) async {
      await loadAppFonts(tester);
      final reason = 'I keep the low cards. ' * 10;
      Future<double> reasonHeight(double height) async {
        await pumpThemed(
          tester,
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 328, maxHeight: height),
                child: SeatHeader(
                  name: 'Terse',
                  score: 0,
                  reason: reason,
                  taken: TakenCards([
                    for (final card in fullDeck().take(30))
                      (card: card, held: true),
                  ]),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        final text = find.textContaining('I keep the low cards.');
        expectOnScreen(tester, text, within: find.byType(SeatHeader));
        return tester.getSize(text).height;
      }

      final one = await reasonHeight(130);
      expect(await reasonHeight(400), closeTo(2 * one, 1));
    });

    testWidgets('more than the left column is high can be scrolled to', (
      tester,
    ) async {
      await loadAppFonts(tester);
      final deck = fullDeck().take(30).toList();
      await pumpThemed(
        tester,
        Scaffold(
          body: Center(
            child: SizedBox(
              width: 188,
              height: 148,
              child: TableSideColumn(
                taken: TakenCards([
                  for (final card in deck) (card: card, held: true),
                ]),
                status: 'Your turn',
                note: 'A note',
                deadwood: const Text('Deadwood'),
              ),
            ),
          ),
        ),
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
      expectOnScreen(tester, find.text('Deadwood'));
      await tester.ensureVisible(small('${deck.last}'));
      await tester.pump();
      expectOnScreen(
        tester,
        small('${deck.last}'),
        within: find.byType(TableSideColumn),
      );
    });
  });

  group('in landscape', () {
    const phone = Size(908, 419);
    const phoneInsets = EdgeInsets.only(left: 38, bottom: 20);

    /// The app's fonts, so texts are as wide as on a phone.
    Future<void> loadFonts(WidgetTester tester) async {
      await tester.runAsync(() async {
        for (final (family, file) in [
          ('Inter', 'Inter'),
          ('Space Grotesk', 'SpaceGrotesk'),
        ]) {
          await (FontLoader(
            family,
          )..addFont(rootBundle.load('assets/fonts/$file.ttf'))).load();
        }
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
    }

    Finder button(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );

    final sort = find.ancestor(
      of: find.textContaining(RegExp('^Sort')),
      matching: find.byType(OutlinedButton),
    );

    /// You are to discard, may knock and have three ways to group your hand.
    final threeWays = Position(26542, 'pass; pass; draw stock');

    /// The [actions] are 16 from `Sort`, or at least 8 for the one below it
    /// when even buttons 44 high leave no more. The first one stands beside
    /// `Sort` only when they do not all fit below it.
    void expectClearOfSort(WidgetTester tester, List<String> actions) {
      final s = tester.getRect(sort);
      final rects = [for (final a in actions) tester.getRect(button(a))];
      final n = rects.length;
      final height = rects.last.bottom - s.top;
      final beside = rects.first.top < s.bottom;
      expect(
        beside,
        height < 44 + 16 + n * 44 + (n - 1) * 8 - 0.01,
        reason: '$n actions in $height',
      );
      if (beside) {
        expect(rects.first.top, closeTo(s.top, 0.01));
        expect(rects.first.right, closeTo(s.left - 16, 0.01));
        expect(rects.first.width, greaterThanOrEqualTo(64));
      }
      final below = beside ? rects.skip(1) : rects;
      // Beside `Sort` the first one takes 52, so that the next is 16 below.
      final roomy = !beside || height >= 52 + (n - 1) * (8 + 44) - 0.01;
      for (final r in below) {
        expect(r.right, closeTo(s.right, 0.01));
        expect(
          r.top - s.bottom,
          greaterThanOrEqualTo((roomy ? 16 : 8) - 0.01),
          reason: 'Sort at $s, an action at $r, $n actions in $height',
        );
      }
      for (final r in rects) {
        expect(r.height, greaterThanOrEqualTo(44 - 0.01));
      }
    }

    /// Nothing overflows; the piles, your hand in one row, `Sort`, the bar's
    /// buttons and the [actions] are inside the safe area, and what can be
    /// tapped is large enough.
    void expectFits(
      WidgetTester tester,
      GameController c,
      Size size,
      EdgeInsets insets, {
      List<String> actions = const [],
    }) {
      expect(tester.takeException(), isNull);
      final safe = insets.deflateRect(Offset.zero & size);
      void inside(Finder f, String what) {
        expect(f, findsOneWidget, reason: what);
        final r = tester.getRect(f);
        expect(
          safe.expandToInclude(r),
          safe,
          reason: '$what at $r is outside $safe',
        );
      }

      final taps = {
        'stock': _stock,
        'discard pile': _discardPile,
        'Sort': sort,
        'Menu': find.byTooltip('Menu'),
        'Hand history': find.byTooltip('Hand history'),
        for (final a in actions) a: button(a),
      };
      taps.forEach((what, f) {
        inside(f, what);
        final r = tester.getRect(f);
        expect(r.width, greaterThanOrEqualTo(44), reason: what);
        expect(r.height, greaterThanOrEqualTo(44), reason: what);
      });
      final tops = <double>{};
      for (final card in c.state.hands[0]) {
        final f = find.descendant(
          of: find.byType(ArrangedHand),
          matching: find.bySemanticsLabel('$card'),
        );
        inside(f, '$card');
        tops.add(tester.getRect(f).top);
      }
      expect(tops, hasLength(1), reason: 'one row');
      inside(find.byType(ArrangedHand), 'the hand with its labels');
      for (var i = 1; i < actions.length; i++) {
        expect(
          tester.getRect(button(actions[i])).top,
          closeTo(tester.getRect(button(actions[i - 1])).bottom + 8, 0.01),
        );
      }

      // `Sort`: at the top right of the right column, clear of the rest.
      final s = tester.getRect(sort);
      expect(s.left, greaterThan(tester.getRect(_discardPile).right));
      expect(s.right, closeTo(safe.right - 16, 0.01));
      expect(s.height, 44);
      expect(
        s.top,
        lessThan(tester.getRect(find.byTooltip('Menu')).bottom + 7),
      );
      final others = {
        for (final a in actions) a: button(a),
        for (final text in [
          'Tap a card to discard or move it',
          'Your opponent is thinking',
        ])
          text: find.text(text),
      };
      others.forEach((what, f) {
        for (final e in f.evaluate()) {
          final r = tester.getRect(find.byElementPredicate((x) => x == e));
          expect(s.overlaps(r), isFalse, reason: 'Sort at $s, $what at $r');
        }
      });
      if (actions.isNotEmpty) expectClearOfSort(tester, actions);
    }

    for (final (size, insets) in [
      (phone, phoneInsets),
      (const Size(640, 360), EdgeInsets.zero),
      (const Size(640, 360), const EdgeInsets.only(bottom: 20)),
    ]) {
      for (final textScale in [1.0, 1.3]) {
        final on =
            '${size.width.round()}x${size.height.round()}, bottom inset '
            '${insets.bottom.round()}, text scale $textScale';

        testWidgets('10 and 11 cards and a two-line reason fit $on', (
          tester,
        ) async {
          await loadFonts(tester);
          final c = _controller(
            ScriptedPlayer(
              reason:
                  'That discard does not fit my hand, so I draw from the '
                  'stock and hope for a better card.',
            ),
            id: 'level2',
          );
          await _show(
            tester,
            c,
            settings: Settings(showReasoningLive: true),
            size: size,
            insets: insets,
            textScale: textScale,
          );
          final upcard = c.state.discardPile.last;
          expectFits(
            tester,
            c,
            size,
            insets,
            actions: ['Pass', 'Take $upcard'],
          );

          await _playTurn(tester, c);
          await tester.pumpAndSettle();
          expect(c.state.hands[0], hasLength(10));
          expect(find.textContaining('That discard does not'), findsOneWidget);
          expectFits(tester, c, size, insets);

          await tester.tap(_stock);
          await tester.pumpAndSettle();
          expect(c.state.hands[0], hasLength(11));
          expect(find.text('New'), findsOneWidget);
          expect(find.text('Tap a card to discard or move it'), findsOneWidget);
          expectFits(tester, c, size, insets);
        });

        testWidgets('three actions and both kinds of chips fit $on', (
          tester,
        ) async {
          await loadFonts(tester);
          final net = (await tester.runAsync(NetAsset.handGuess.load))!;
          final k = _at(knockPosition);
          final knock = legalActions(k.state).whereType<Knock>().first;
          await _show(
            tester,
            k,
            insights: _insights(
              k,
              Settings(showGuess: true, showNeuralMoves: true),
              guessWeights: () async => net,
              level1Bot: FixedNet({knock: 0.6}).call,
            ),
            size: size,
            insets: insets,
            textScale: textScale,
          );
          await tester.pump();
          await _tapCard(tester, knock.discard);
          await tester.pump(const Duration(seconds: 1));
          expect(
            find.byKey(const ValueKey('arranged-hand-guess')),
            findsNWidgets(11),
          );
          expect(
            find.byKey(const ValueKey('arranged-hand-move-chance')),
            findsNWidgets(11),
          );
          expectFits(
            tester,
            k,
            size,
            insets,
            actions: ['Move', 'Knock', 'Discard ${knock.discard}'],
          );
        });

        for (final neural in [false, true]) {
          testWidgets('Sort with three ways keeps its place $on, '
              'chances $neural', (tester) async {
            await loadFonts(tester);
            final c = _at(threeWays);
            await _show(
              tester,
              c,
              insights: _insights(c, Settings(showNeuralMoves: neural)),
              size: size,
              insets: insets,
              textScale: textScale,
            );
            await tester.pump(const Duration(seconds: 1));
            expect(find.text('Sort · 3 ways'), findsOneWidget);
            expect(find.text('Tap a card to discard or move it'), findsOne);
            expectFits(tester, c, size, insets);
            final before = tester.getRect(sort);

            final knock = legalActions(c.state).whereType<Knock>().first;
            await _tapCard(tester, knock.discard);
            await tester.pump(const Duration(seconds: 1));
            final actions = ['Move', 'Knock', 'Discard ${knock.discard}'];
            expectFits(tester, c, size, insets, actions: actions);
            expect(tester.getRect(sort), before);
            // One line: the first action, 16 left of `Sort`.
            final move = tester.getRect(button('Move'));
            expect(move.top, closeTo(before.top, 0.01));
            expect(move.right, closeTo(before.left - 16, 0.01));

            await tester.tap(find.text('Move'));
            await tester.pump();
            expectFits(
              tester,
              c,
              size,
              insets,
              actions: ['Cancel', 'Start a new group'],
            );
            expect(tester.getRect(sort), before);
          });
        }

        testWidgets("a new card's chip covers no action and no hint $on", (
          tester,
        ) async {
          await loadFonts(tester);
          final k = _at(knockPosition.back(1));
          await _show(
            tester,
            k,
            insights: _insights(k, Settings(showNeuralMoves: true)),
            size: size,
            insets: insets,
            textScale: textScale,
          );
          final height = tester.getSize(_stock).height;
          await tester.tap(_stock);
          await tester.pump(); // The card leaves the pile.
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(tester.getSize(_stock).height, height);
          final drawn = _shown(tester).fresh!;
          expect(_shown(tester).cards.last, drawn);
          final card = find.descendant(
            of: find.byType(ArrangedHand),
            matching: find.bySemanticsLabel('$drawn'),
          );
          Rect chip() => tester.getRect(
            find.descendant(
              of: card,
              matching: find.byKey(const ValueKey('arranged-hand-move-chance')),
            ),
          );
          void expectClearOf(String text) {
            final at = tester.getRect(find.text(text));
            // Under it, or the test shows nothing.
            expect(at.left, lessThan(chip().right));
            expect(
              chip().top,
              greaterThanOrEqualTo(at.bottom),
              reason: '${chip()} covers "$text" at $at',
            );
          }

          expectClearOf('Tap a card to discard or move it');
          expectFits(tester, k, size, insets);

          await _tapCard(tester, drawn);
          await tester.pump(const Duration(seconds: 1));
          expectClearOf('Discard $drawn');
          expectFits(
            tester,
            k,
            size,
            insets,
            actions: ['Move', 'Knock', 'Discard $drawn'],
          );
        });

        testWidgets('the thinking opponent fits $on', (tester) async {
          await loadFonts(tester);
          final bot = GatedPlayer(ScriptedPlayer(), gate: Completer());
          final pacing = SteppedPacing();
          final c = _controller(bot, pacing: pacing, id: 'level2');
          await _show(
            tester,
            c,
            size: size,
            insets: insets,
            textScale: textScale,
          );
          expect(find.bySemanticsLabel('Face-down card'), findsNWidgets(10));
          await tester.tap(find.text('Pass'));
          for (var i = 0; i < 12; i++) {
            pacing.tick();
          }
          await tester.pump();
          expect(find.text('Thinking 1.2s'), findsOneWidget);
          expect(find.text('Your opponent is thinking'), findsOneWidget);
          expect(find.bySemanticsLabel('Face-down card'), findsNothing);
          expectFits(tester, c, size, insets);
          bot.gate!.complete();
          await tester.pump();
        });
      }
    }

    testWidgets('the parts are where they belong at 908x419', (tester) async {
      await loadFonts(tester);
      final c = _controller(ScriptedPlayer(), id: 'level2');
      await _show(tester, c, size: phone, insets: phoneInsets);
      Rect rect(Finder f) => tester.getRect(f);

      // The top bar: one line, 16 from the left and 10 from the top.
      final menu = rect(find.byTooltip('Menu'));
      expect(menu.topLeft, const Offset(54, 10));
      final name = rect(find.text('Level 2 bot'));
      final backs = rect(find.bySemanticsLabel('Face-down card').first);
      final score = rect(find.text('Game to 100'));
      final history = rect(find.byTooltip('Hand history'));
      expect(history.topRight, const Offset(892, 10));
      expect(name.left, greaterThan(menu.right));
      expect(backs.left, greaterThan(name.right));
      expect(score.left, greaterThan(backs.right));
      expect(history.left, greaterThan(score.right));
      for (final r in [name, score]) {
        expect(r.top, greaterThanOrEqualTo(menu.top));
        expect(r.bottom, lessThanOrEqualTo(menu.bottom));
      }
      expect(find.text('Score 0'), findsNothing);

      // Three columns: the status, the piles, the actions.
      final status = rect(find.text('Your turn: take the upcard or pass.'));
      final deadwood = rect(
        find.textContaining('Deadwood', findRichText: true),
      );
      final pass = rect(button('Pass'));
      final take = rect(button('Take ${c.state.discardPile.last}'));
      expect(status.left, 54);
      expect(status.right, lessThan(rect(_stock).left));
      expect(deadwood.top, greaterThan(status.bottom));
      expect(rect(sort).topRight, Offset(892, status.top));
      expect(rect(sort).left, greaterThan(rect(_discardPile).right));
      expect(rect(sort).bottom, lessThanOrEqualTo(pass.top - 16));
      expect(rect(_discardPile).right, lessThan(pass.left));
      expect(take.top, pass.bottom + 8);
      expect((pass.height, take.height), (52, 52));
      expect(take.bottom, closeTo(deadwood.bottom, 0.01));

      // The hand: 72 wide cards, centred.
      final cards = [
        for (final card in _shown(tester).cards)
          rect(find.bySemanticsLabel('$card').last),
      ];
      expect(cards.map((r) => r.width).toSet(), {72});
      expect((cards.first.left + cards.last.right) / 2, closeTo(473, 0.01));
      expect(cards.first.top, greaterThan(take.bottom));
    });

    testWidgets('the cards are 56 wide on a low screen', (tester) async {
      final c = _controller(ScriptedPlayer());
      await _show(tester, c, size: const Size(640, 360));
      expect(
        tester.widget<ArrangedHand>(find.byType(ArrangedHand)).cardWidth,
        56,
      );
    });

    for (final (size, applies) in [
      (const Size(1000, 599), true),
      (const Size(1000, 600), false),
      (const Size(590, 590), false),
      (const Size(360, 640), false),
    ]) {
      testWidgets('the layout applies at $size: $applies', (tester) async {
        final c = _controller(ScriptedPlayer());
        await _show(tester, c, size: size);
        tester.takeException(); // Portrait does not fit a low screen.
        expect(
          tester.widget<ArrangedHand>(find.byType(ArrangedHand)).oneRow,
          applies,
        );
        expect(
          find.byType(SeatHeader),
          applies ? findsNothing : findsOneWidget,
        );
      });
    }

    testWidgets('Sort is in the same place with no, one and three actions', (
      tester,
    ) async {
      await loadFonts(tester);
      final bot = GatedPlayer(ScriptedPlayer(), gate: Completer());
      final c = _controller(bot);
      await _show(tester, c, size: phone, insets: phoneInsets);
      final pass = find.text('Pass');
      // The top right of the right column, right of the piles.
      void expectPlace() {
        final place = tester.getRect(sort);
        expect(place.topRight, const Offset(892, 60));
        expect(place.left, greaterThan(tester.getRect(_discardPile).right));
      }

      expectPlace();

      // The opponent's turn: no action and no hint, then `Move` alone.
      await tester.tap(pass);
      await tester.pump();
      expect(pass, findsNothing);
      expect(button('Move'), findsNothing);
      expectPlace();
      await _tapCard(tester, _shown(tester).cards.first);
      expect(button('Move'), findsOneWidget);
      expect(tester.getRect(button('Move')).height, 52);
      expectPlace();
      bot.gate!.complete();
      await tester.pump();

      // Another game is another table.
      await tester.pumpWidget(const SizedBox());
      final k = _at(knockPosition);
      await _show(tester, k, size: phone, insets: phoneInsets);
      final knock = legalActions(k.state).whereType<Knock>().first;
      await _tapCard(tester, knock.discard);
      expect(button('Knock'), findsOneWidget);
      expectPlace();
    });

    for (final width in [640.0, 908.0]) {
      testWidgets('one, two and three actions keep clear of Sort at every '
          'height, $width wide', (tester) async {
        await loadFonts(tester);
        for (var height = 340.0; height <= 460; height += 4) {
          final size = Size(width, height);
          final bot = GatedPlayer(ScriptedPlayer(), gate: Completer());
          final c = _controller(bot);
          await _show(tester, c, size: size);
          final place = tester.getRect(sort);
          expectClearOfSort(tester, [
            'Pass',
            'Take ${c.state.discardPile.last}',
          ]);

          await tester.tap(find.text('Pass'));
          await tester.pump();
          await _tapCard(tester, _shown(tester).cards.first);
          expectClearOfSort(tester, ['Move']);
          expect(tester.getRect(sort), place);
          bot.gate!.complete();
          await tester.pump();
          await tester.pumpWidget(const SizedBox());

          final k = _at(knockPosition);
          await _show(tester, k, size: size);
          final knock = legalActions(k.state).whereType<Knock>().first;
          await _tapCard(tester, knock.discard);
          expectClearOfSort(tester, [
            'Move',
            'Knock',
            'Discard ${knock.discard}',
          ]);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      });
    }

    testWidgets('the deadwood stays at the bottom left when Sort is tapped', (
      tester,
    ) async {
      await loadFonts(tester);
      final c = _controller(ScriptedPlayer(), seed: twoWaysSeed);
      await _show(tester, c, size: phone);
      final deadwood = find.textContaining('Deadwood', findRichText: true);
      final place = tester.getRect(sort);
      final before = tester.getRect(deadwood);
      expect(before.left, 16);

      await tester.tap(sort);
      await tester.pump();
      expect(find.textContaining('best', findRichText: true), findsOneWidget);
      expect(tester.getRect(sort), place);
      expect(tester.getRect(deadwood).bottomLeft, before.bottomLeft);
    });

    testWidgets('the note that a model gives no reasons is shown', (
      tester,
    ) async {
      final c = _controller(ScriptedPlayer(), id: 'terse-0.8b');
      await _show(
        tester,
        c,
        settings: Settings(showReasoningLive: true),
        size: phone,
        insets: phoneInsets,
      );
      expect(find.text('This model plays without reasons.'), findsOneWidget);
    });

    testWidgets('a card can be dragged to another group and to the pile', (
      tester,
    ) async {
      final c = _controller(ScriptedPlayer());
      await _show(tester, c, size: phone, insets: phoneInsets);
      final cards = _shown(tester).cards;
      final last = tester.getRect(find.bySemanticsLabel('${cards.last}'));
      await _dragCardTo(tester, cards.first, last.center + const Offset(9, 0));
      expect(_after(tester, cards.last), cards.first);

      await tester.tap(find.text('Pass'));
      await tester.pump();
      await tester.tap(_stock);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await _dragCardTo(tester, cards[1], tester.getCenter(_discardPile));
      expect(
        c.state.history.where((h) => h.seat == 0).last.action,
        Discard(cards[1]),
      );
    });

    testWidgets('a drawn card slides from its pile', (tester) async {
      final c = _controller(ScriptedPlayer());
      await _show(tester, c, size: phone, insets: phoneInsets);
      await tester.tap(find.text('Pass'));
      await tester.pump();
      final stock = tester.getRect(_stock);
      await tester.tap(_stock);
      await tester.pump();
      final drawn = find.bySemanticsLabel('${c.state.hands[0].last}');
      expect((tester.getTopLeft(drawn) - stock.topLeft).distance, lessThan(12));
      await tester.pumpAndSettle();
      expect(tester.getRect(drawn).top, greaterThan(stock.bottom));
    });

    testWidgets('turning the phone keeps the selection and the order, and a '
        'card can be dropped on the pile at once', (tester) async {
      final c = _controller(ScriptedPlayer());
      await _show(tester, c);
      await tester.tap(find.text('Pass'));
      await tester.pump();
      await tester.tap(_stock);
      await tester.pump(const Duration(seconds: 1));
      final cards = _shown(tester).cards;
      await _tapCard(tester, cards.first);
      await tester.tap(find.text('Move'));
      await tester.pump();
      await _tapCard(tester, cards[4]);
      await _tapCard(tester, cards[2]);
      await tester.pump(const Duration(seconds: 1));
      final before = _shown(tester);
      final state = c.state;

      for (final (size, insets) in [
        (phone, phoneInsets),
        (const Size(390, 844), EdgeInsets.zero),
        (phone, phoneInsets),
      ]) {
        setPhoneView(tester, size: size, insets: insets);
        await tester.pump();
        await tester.pump();
        expect(_shown(tester), before);
        expect(
          tester.widget<ArrangedHand>(find.byType(ArrangedHand)).selected,
          cards[2],
        );
        expect(find.text('Discard ${cards[2]}'), findsOneWidget);
        expect(c.state, same(state));
      }

      await _dragCardTo(tester, cards[2], tester.getCenter(_discardPile));
      expect(
        c.state.history.where((h) => h.seat == 0).last.action,
        Discard(cards[2]),
      );
    });
  });
}
