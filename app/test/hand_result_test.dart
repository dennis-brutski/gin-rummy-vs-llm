import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_reviewer.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/review_panel.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/fake_pacing.dart';
import 'support/fake_review_run.dart';
import 'support/phone_view.dart';
import 'support/positions.dart';
import 'support/seats.dart';

import 'package:material_ui/material_ui.dart' hide Action, Card;

/// Greedy that explains itself, standing in for an LLM.
class _Explaining implements Player {
  final _greedy = GreedyPlayer();
  var _n = 0;

  @override
  String get name => 'Chatty 2B';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final d = await _greedy.decide(view, legal);
    _n++;
    return Decision(d.action, reason: 'Reason number $_n');
  }
}

/// Greedy whose reasons read `<prefix> <n>`.
class _Saying implements Player {
  _Saying(this.prefix);

  final String prefix;
  final _greedy = GreedyPlayer();
  var _n = 0;

  @override
  String get name => prefix;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final d = await _greedy.decide(view, legal);
    _n++;
    return Decision(d.action, reason: '$prefix $_n');
  }
}

/// A game with [seats] restored at [at], or new on seed 3; it plays without
/// waits and is disposed after the test.
GameController _game(List<SeatInfo> seats, {Position? at}) {
  final c = GameController(
    seats: seats,
    seed: at?.seed ?? 3,
    store: MemoryGameStore(),
    replay: at?.actions ?? const [],
    pacing: const InstantPacing(),
  );
  addTearDown(c.dispose);
  return c;
}

GameController _restored(Position at) =>
    _game([humanSeat(GreedyPlayer()), level1Seat()], at: at);

Future<void> _show(
  WidgetTester tester,
  GameController c, {
  VoidCallback? onNext,
  VoidCallback? onHome,
}) async {
  setPhoneView(tester);
  await pumpThemed(
    tester,
    HandResultScreen(
      controller: c,
      onNext: onNext ?? () {},
      onHome: onHome ?? () {},
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('knock result shows points and both hands', (tester) async {
    final c = _restored(knockedHand);
    final r = c.lastHandResult!;
    var next = 0;
    await _show(tester, c, onNext: () => next++);

    expect(find.text('Knock +${r.points}'), findsOneWidget);
    final scorer = c.seats[r.winner!].participant.label;
    expect(find.textContaining('$scorer score'), findsOneWidget);
    expect(find.text('Hand ${c.state.handNo}'.toUpperCase()), findsOneWidget);
    for (final hand in c.state.hands) {
      for (final card in hand) {
        expect(find.bySemanticsLabel(card.toString()), findsOneWidget);
      }
    }
    expect(
      find.text('Deadwood ${r.knockerMelds!.deadwoodPoints}'),
      findsWidgets,
    );
    if (r.laidOff.isNotEmpty) {
      expect(
        find.textContaining('Laid off: ${r.laidOff.join(' ')}'),
        findsOneWidget,
      );
    }
    expect(
      find.bySemanticsLabel(
        'Score, You ${c.state.scores[0]}, Level 1 bot ${c.state.scores[1]}',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Game over'), findsNothing);
    await tester.tap(find.text('Next hand'));
    expect(next, 1);
  });

  testWidgets('a hand drawn with cards left in the stock says only that it is '
      'a draw', (tester) async {
    // Both players take every discard until the hand is drawn.
    const seed = 3;
    final actions = <Action>[];
    var s = newGame(seed);
    while (s.phase != Phase.handOver && actions.length < 100) {
      final top = s.discardPile.lastOrNull;
      final a = switch (s.phase) {
        Phase.upcard => TakeUpcard(top!),
        Phase.draw => TakeDiscard(top!),
        _ => legalActions(s).whereType<Discard>().first,
      };
      actions.add(a);
      s = apply(s, a);
    }
    expect(s.phase, Phase.handOver);
    expect(s.stock.length, greaterThan(2));
    final at = Position(seed, actions.map((a) => a.id).join('; '));

    await _show(tester, _restored(at));
    expect(find.text('Draw'), findsOneWidget);
    expect(find.text('The hand is a draw. Nobody scores.'), findsOneWidget);
    expect(find.text('Next hand'), findsOneWidget);
  });

  testWidgets('undercut headline', (tester) async {
    final c = _restored(undercutHand);
    final r = c.lastHandResult!;
    await _show(tester, c);
    expect(find.text('Undercut! +${r.points}'), findsOneWidget);
    expect(find.textContaining('Knock +'), findsNothing);
    final defender = c.seats[1 - r.knocker!].participant.label;
    expect(find.textContaining('$defender score'), findsOneWidget);
  });

  testWidgets('an undercut is explained by its bonus and the difference', (
    tester,
  ) async {
    final c = _restored(undercutHand);
    final r = c.lastHandResult!;
    await _show(tester, c);
    final difference =
        r.knockerMelds!.deadwoodPoints - r.defenderMelds!.deadwoodPoints;
    expect(
      find.textContaining('Undercut: 25 bonus + $difference difference.'),
      findsOneWidget,
    );
  });

  testWidgets('gin is explained by its bonus and the deadwood', (tester) async {
    final c = _restored(ginHand);
    final deadwood = c.lastHandResult!.defenderMelds!.deadwoodPoints;
    await _show(tester, c);
    expect(
      find.textContaining('Gin: 25 bonus + $deadwood deadwood.'),
      findsOneWidget,
    );
  });

  testWidgets('AI reasons listed after the hand', (tester) async {
    final c = _game([
      humanSeat(GreedyPlayer()),
      seatOf('chatty-2b', _Explaining()),
    ]);
    await c.start();
    expect(c.lastHandResult, isNotNull);
    await _show(tester, c);

    expect(find.text('How Chatty 2B played the hand'), findsOneWidget);
    final aiMoves = c.state.history.where((h) => h.seat == 1).length;
    expect(aiMoves, greaterThan(0));
    for (var n = 1; n <= aiMoves; n++) {
      expect(find.textContaining('“Reason number $n”'), findsOneWidget);
    }
    expect(find.textContaining('Reason number ${aiMoves + 1}'), findsNothing);

    // The bot gives no reasons: no section.
    final b = _restored(knockedHand);
    await _show(tester, b);
    expect(find.textContaining('played the hand'), findsNothing);
  });

  testWidgets('with no human seat, each model lists its own moves', (
    tester,
  ) async {
    final c = _game([
      seatOf('terse-0.8b', _Saying('Terse')),
      seatOf('chatty-2b', _Saying('Chatty')),
    ]);
    await c.start();
    expect(c.lastHandResult, isNotNull);
    await _show(tester, c);

    expect(find.text('How Terse 0.8B played the hand'), findsOneWidget);
    expect(find.text('How Chatty 2B played the hand'), findsOneWidget);
    for (final (seat, who) in [(0, 'Terse'), (1, 'Chatty')]) {
      final moves = c.state.history.where((h) => h.seat == seat).length;
      expect(moves, greaterThan(0));
      for (var n = 1; n <= moves; n++) {
        expect(find.textContaining('“$who $n”'), findsOneWidget);
      }
    }
  });

  testWidgets('a model in seat 1 against a bot lists its moves', (
    tester,
  ) async {
    final c = _game([seatOf('terse-0.8b', _Saying('Terse')), level1Seat()]);
    await c.start();
    expect(c.lastHandResult, isNotNull);
    await _show(tester, c);

    expect(find.text('How Terse 0.8B played the hand'), findsOneWidget);
    expect(find.text('How Level 1 bot played the hand'), findsNothing);
    expect(find.textContaining('“Terse 1”'), findsOneWidget);
  });

  testWidgets('game over with no human seat: the winner wins', (tester) async {
    final c = _game([
      seatOf('terse-0.8b', GreedyPlayer()),
      seatOf('chatty-2b', GreedyPlayer()),
    ], at: greedyGame);
    expect(c.state.phase, Phase.gameOver);
    final w = c.lastHandResult!.winner!;
    final f = c.state.finalScores!;
    await _show(tester, c);
    final who = w == 0 ? 'Terse 0.8B wins' : 'Chatty 2B wins';
    expect(find.text('Game over: $who ${f[w]}–${f[1 - w]}'), findsOneWidget);
  });

  testWidgets('game over shows winner and Home', (tester) async {
    final c = _restored(greedyGame);
    expect(c.state.phase, Phase.gameOver);
    final w = c.lastHandResult!.winner!;
    final f = c.state.finalScores!;
    var home = 0;
    await _show(tester, c, onHome: () => home++);
    final who = w == 0 ? 'You win' : 'Level 1 bot wins';
    expect(find.text('Game over: $who ${f[w]}–${f[1 - w]}'), findsOneWidget);
    expect(find.text('Next hand'), findsNothing);
    await tester.tap(find.text('Home'));
    expect(home, 1);
  });

  testWidgets('the last hand of a game offers the review of the game', (
    tester,
  ) async {
    final reviewer = fakeReviewer();
    addTearDown(reviewer.dispose);
    final opened = <SavedGame>[];
    final button = find.widgetWithText(OutlinedButton, 'Review of the game');
    Future<void> show(GameController c, {double textScale = 1}) => pumpThemed(
      tester,
      HandResultScreen(
        controller: c,
        reviewer: reviewer,
        onReviewGame: opened.add,
        onNext: () {},
        onHome: () {},
      ),
      textScale: textScale,
    );

    await loadAppFonts(tester);
    for (final (size, textScale) in [
      (const Size(390, 844), 1.0),
      (const Size(360, 640), 2.0),
      (landscapePhone, 1.0),
      (const Size(640, 360), 1.3),
      (const Size(568, 320), 3.0),
    ]) {
      setPhoneView(tester, size: size);
      final c = _restored(greedyGame);
      await show(c, textScale: textScale);
      expect(tester.takeException(), isNull, reason: '$size');
      expectOnScreen(tester, button, tappable: true);
      final home = find.widgetWithText(FilledButton, 'Home');
      expectOnScreen(tester, home, tappable: true);
      expect(tester.getRect(button).bottom, lessThan(tester.getRect(home).top));
      await tester.tap(button);
      expect(opened.last.toJson(), c.saved.toJson());

      // Neither a hand before the last nor a match has it.
      await show(_restored(knockedHand), textScale: textScale);
      expect(button, findsNothing);
      await show(
        _game([level1Seat(), level1Seat()], at: greedyGame),
        textScale: textScale,
      );
      expect(button, findsNothing);
    }
    expect(opened, hasLength(5));
  });

  group('the review', () {
    late List<FakeReviewRun> runs;
    setUp(() => runs = []);

    /// Shows the end of the hand of [c] while it is reviewed.
    Future<HandReviewer> show(
      WidgetTester tester,
      GameController c, {
      VoidCallback? onNext,
      void Function(SavedGame game, int step)? onShow,
      Size size = const Size(390, 844),
      double textScale = 1,
    }) async {
      final reviewer = fakeReviewer(runs: runs, batch: 5);
      addTearDown(reviewer.dispose);
      reviewer.add(c.saved, handNo: c.state.handNo);
      await loadAppFonts(tester);
      setPhoneView(tester, size: size);
      await pumpThemed(
        tester,
        HandResultScreen(
          controller: c,
          reviewer: reviewer,
          onShow: onShow,
          onNext: onNext ?? () {},
          onHome: () {},
        ),
        textScale: textScale,
      );
      await tester.pump();
      return reviewer;
    }

    /// Ends the review: the first task found [costly], if given.
    Future<void> finish(WidgetTester tester, [CostlyMove? costly]) async {
      for (var first = true; !runs.last.closed; first = false) {
        final (:tasks, :answer) = runs.last.asked.last;
        answer.complete([
          for (final (i, _) in tasks.indexed)
            (costly: first && i == 0 ? costly : null, luck: 0),
        ]);
        await tester.pump();
        await tester.pump();
      }
    }

    double top(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

    testWidgets('is below both hands and above the stock and the moves of the '
        'model', (tester) async {
      final c = _game([
        humanSeat(GreedyPlayer()),
        seatOf('chatty-2b', _Explaining()),
      ]);
      await c.start();
      await show(tester, c);
      expect(find.text('Checking your moves…'), findsOneWidget);
      await finish(tester);
      expect(find.text('Checking your moves…'), findsNothing);
      final review = top(tester, find.text('Review'));
      for (final card in c.state.hands.expand((h) => h)) {
        expect(
          tester.getRect(find.bySemanticsLabel('$card')).bottom,
          lessThan(review),
        );
      }
      final stock = top(tester, find.byType(StockLeft));
      expect(stock, greaterThan(review));
      expect(
        top(tester, find.text('How Chatty 2B played the hand')),
        greaterThan(stock),
      );
    });

    testWidgets('of a drawn hand shows like any other', (tester) async {
      const seed = 3;
      final actions = <String>[];
      var s = newGame(seed);
      while (!s.isHandOver) {
        final top = s.discardPile.lastOrNull;
        final a = switch (s.phase) {
          Phase.upcard => TakeUpcard(top!),
          Phase.draw => TakeDiscard(top!),
          _ => legalActions(s).whereType<Discard>().first,
        };
        actions.add(a.id);
        s = apply(s, a);
      }
      final c = _restored(Position(seed, actions.join('; ')));
      expect(c.lastHandResult!.winner, isNull);
      await show(tester, c);
      await finish(tester);
      expect(find.textContaining('Chance to win 50% → '), findsOneWidget);
      expect(find.text('No costly move found'), findsOneWidget);
    });

    testWidgets('Show opens the game so far just before the move', (
      tester,
    ) async {
      // Seat 0 passed at the third hand's first move.
      final c = _restored(greedyGame);
      final hand = greedyGame.actions.indexOf('take upcard 3♣');
      final third = _restored(greedyGame.take(hand));
      expect((c.state.handNo, third.state.handNo), (4, 3));
      final shown = <(SavedGame, int)>[];
      await show(
        tester,
        third,
        onShow: (game, step) => shown.add((game, step)),
      );
      await finish(tester, (
        move: 4,
        played: const PassUpcard(),
        better: const DrawStock(),
        chancePlayed: 0.4,
        chanceBetter: 0.6,
      ));
      await tester.ensureVisible(find.text('Show'));
      await tester.tap(find.text('Show'));
      final (game, step) = shown.single;
      expect(game.toJson(), third.saved.toJson());
      final at = third.steps[step];
      expect((at.state.handNo, at.state.history.length), (3, 4));
    });

    testWidgets('"Next hand" works meanwhile', (tester) async {
      var next = 0;
      await show(tester, _restored(knockedHand), onNext: () => next++);
      expect(find.text('Checking your moves…'), findsOneWidget);
      await tester.tap(find.text('Next hand'));
      expect(next, 1);
    });

    testWidgets('that fails goes away, and "Next hand" still works', (
      tester,
    ) async {
      var next = 0;
      await show(tester, _restored(knockedHand), onNext: () => next++);
      runs.single.fail();
      await tester.pump();
      await tester.pump();
      expect(find.text('Review'), findsNothing);
      expect(find.byType(StockLeft), findsOneWidget);
      await tester.tap(find.text('Next hand'));
      expect(next, 1);
    });

    for (final size in [const Size(360, 640), const Size(640, 360)]) {
      testWidgets('at text scale 2 on ${size.width.round()}x'
          '${size.height.round()} does not overflow', (tester) async {
        final c = _restored(undercutHand);
        await show(tester, c, size: size, textScale: 2);
        expect(tester.takeException(), isNull);
        await finish(tester, (
          move: 4,
          played: const PassUpcard(),
          better: const DrawStock(),
          chancePlayed: 0.4,
          chanceBetter: 0.6,
        ));
        await tester.ensureVisible(find.text('Show'));
        await tester.pump();
        expectOnScreen(
          tester,
          find.widgetWithText(OutlinedButton, 'Show'),
          tappable: true,
        );
        expect(tester.takeException(), isNull);
        final review = top(tester, find.text('Review'));
        for (final card in c.state.hands.expand((h) => h)) {
          expect(top(tester, find.bySemanticsLabel('$card')), lessThan(review));
        }
      });
    }
  });

  testWidgets('the cards left in the stock are there without a review, also '
      'in a match', (tester) async {
    for (final you in [humanSeat(GreedyPlayer()), level1Seat()]) {
      final c = _game([you, level1Seat()], at: knockedHand);
      await _show(tester, c);
      final line = find.bySemanticsLabel(
        'Cards left in the stock ${c.state.stock.length}',
      );
      await tester.ensureVisible(line);
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.text('Review'), findsNothing);
      final next = find.bySemanticsLabel('${c.state.stock.last}');
      final last = find.bySemanticsLabel('${c.state.stock.first}');
      expect(
        tester.getTopLeft(next).dy,
        lessThan(tester.getTopLeft(last).dy),
      );
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('in landscape', () {
    Future<void> show(
      WidgetTester tester,
      GameController c, {
      Size size = landscapePhone,
      EdgeInsets insets = landscapeInsets,
      double textScale = 1,
    }) async {
      setPhoneView(tester, size: size, insets: insets);
      await pumpThemed(
        tester,
        HandResultScreen(controller: c, onNext: () {}, onHome: () {}),
        textScale: textScale,
      );
      await tester.pump();
    }

    /// The panel of a hand, by its deadwood line.
    Finder panelOf(String name) => find
        .ancestor(
          of: find.textContaining(name),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.padding == const EdgeInsets.all(12),
          ),
        )
        .first;

    for (final (what, at, button) in [
      ('a knock', knockedHand, 'Next hand'),
      ('an undercut', undercutHand, 'Next hand'),
      ('gin', ginHand, 'Next hand'),
      ('the end of the game', greedyGame, 'Home'),
    ]) {
      for (final (:size, :insets, :textScale) in landscapeCases) {
        testWidgets('$what fits ${size.width.round()}x${size.height.round()} '
            'at text scale $textScale', (tester) async {
          await loadAppFonts(tester);
          final c = _restored(at);
          await show(
            tester,
            c,
            size: size,
            insets: insets,
            textScale: textScale,
          );
          expect(tester.takeException(), isNull);

          final big = find.widgetWithText(FilledButton, button);
          expectOnScreen(tester, big, tappable: true);
          final width = tester.getSize(big).width;
          expect(width, size == landscapePhone ? 300 : lessThan(300));
          final score = find.bySemanticsLabel(RegExp('^Score, '));
          expectOnScreen(tester, score);
          final over = find.textContaining('Game over: ');
          if (button == 'Home') {
            expectOnScreen(tester, over);
          } else {
            expect(over, findsNothing);
          }

          if (size != landscapePhone || textScale != 1) return;
          // One line at the bottom.
          final line = tester.getRect(big);
          for (final f in [score, if (button == 'Home') over]) {
            expect(tester.getCenter(f).dy, closeTo(line.center.dy, 12));
            expect(tester.getRect(f).right, lessThan(line.left));
          }
          final middle = find.byType(SingleChildScrollView);
          for (final card in c.state.hands.expand((h) => h)) {
            expectOnScreen(
              tester,
              find.bySemanticsLabel('$card'),
              within: middle,
            );
          }
        });
      }
    }

    testWidgets('the knocker is at the left, both hands the same size', (
      tester,
    ) async {
      await loadAppFonts(tester);
      final c = _restored(knockedHand);
      final k = c.lastHandResult!.knocker!;
      await show(tester, c);
      final knocker = tester.getRect(panelOf('(knocked)'));
      final all = find.byWidgetPredicate(
        (w) => w is Container && w.padding == const EdgeInsets.all(12),
      );
      expect(all, findsNWidgets(2));
      final other = tester.getRect(all.at(1));
      expect(tester.getRect(all.at(0)), knocker);
      expect(knocker.right, lessThan(other.left));
      expect(knocker.top, other.top);
      expect(knocker.size, other.size);
      for (final (seat, rect) in [(k, knocker), (1 - k, other)]) {
        for (final card in c.state.hands[seat]) {
          expect(
            rect.contains(tester.getCenter(find.bySemanticsLabel('$card'))),
            isTrue,
          );
        }
      }
    });

    testWidgets('the sentence is beside the headline', (tester) async {
      await loadAppFonts(tester);
      final c = _restored(knockedHand);
      await show(tester, c);
      final title = tester.getRect(find.textContaining('Knock +'));
      final sentence = tester.getRect(find.textContaining(' knocked with '));
      expect(
        title.left,
        tester.getRect(find.text('HAND ${c.state.handNo}')).left,
      );
      expect(sentence.left, greaterThan(title.right));
      expect(sentence.top, lessThan(title.bottom));
      expect(sentence.bottom, greaterThan(title.top));
    });

    testWidgets("the model's moves are below the hands and scroll", (
      tester,
    ) async {
      await loadAppFonts(tester);
      final c = _game([
        humanSeat(GreedyPlayer()),
        seatOf('chatty-2b', _Explaining()),
      ]);
      await c.start();
      await show(tester, c);
      expect(tester.takeException(), isNull);
      final moves = find.text('How Chatty 2B played the hand');
      for (final card in c.state.hands.expand((h) => h)) {
        expect(
          tester.getRect(find.bySemanticsLabel('$card')).bottom,
          lessThan(tester.getRect(moves).top),
        );
      }
      final last = c.state.history.where((h) => h.seat == 1).length;
      final reason = find.textContaining('“Reason number $last”');
      await tester.ensureVisible(reason);
      await tester.pump();
      expectOnScreen(
        tester,
        reason,
        within: find.byType(SingleChildScrollView),
      );
      expectOnScreen(tester, find.text('Next hand'));
    });

    testWidgets('a small window and large text do not overflow', (
      tester,
    ) async {
      await loadAppFonts(tester);
      for (final at in [undercutHand, greedyGame]) {
        await show(
          tester,
          _restored(at),
          size: const Size(568, 320),
          insets: EdgeInsets.zero,
          textScale: 3,
        );
        expect(tester.takeException(), isNull);
      }
    });
  });
}
