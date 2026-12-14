import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_app/src/ui/hand_view.dart';
import 'package:gin_app/src/ui/playing_card.dart';
import 'package:gin_app/src/ui/seat_header.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';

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
}) => GameController(
  seats: [
    SeatInfo(name: 'You', kind: 'human', player: HumanPlayer()),
    SeatInfo(name: 'Greedy bot', kind: 'bot', player: bot),
  ],
  seed: seed,
  store: MemoryGameStore(),
  replay: replay,
);

Future<void> _show(
  WidgetTester tester,
  GameController c, {
  bool showReasoningLive = false,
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
      ),
    ),
  );
  await tester.pump();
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
    expect(find.textContaining('Knock with'), findsNothing);
    expect(find.text('Big gin'), findsNothing);

    await _tapCard(tester, knockCard);
    expect(find.text('Discard $knockCard'), findsOneWidget);
    expect(find.text('Knock with $knockCard'), findsOneWidget);
    expect(find.textContaining('Gin with'), findsNothing);

    await tester.tap(find.text('Knock with $knockCard'));
    await tester.pump();
    expect(k.state.phase, anyOf(Phase.handOver, Phase.gameOver));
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
}
