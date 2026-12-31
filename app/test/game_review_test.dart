import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_reviewer.dart';
import 'package:gin_app/src/game/review_store.dart';
import 'package:gin_app/src/ui/game_review_screen.dart';
import 'package:gin_app/src/ui/replay_panel.dart';
import 'package:gin_app/src/ui/replay_screen.dart';
import 'package:gin_app/src/ui/review_panel.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_review_run.dart';
import 'support/memory_added_models_file.dart';
import 'support/phone_view.dart';
import 'support/positions.dart';
import 'support/replay_table_fits.dart';

/// You in seat 0 against a bot, four hands.
final _game = SavedGame(
  seed: greedyGame.seed,
  players: ['human', 'level1'],
  actions: greedyGame.actions,
);
final _steps = replaySteps(_game.seed, _game.actions)!;
final _hands = replayHands(_steps);

/// Your discards in hand [number], by their place in the hand.
List<int> _discards(int number) => [
  for (final (i, s) in _hands[number - 1].steps.skip(1).indexed)
    if (s.seat == 0 && s.action is Discard) i,
];

/// The position before move [move] of hand [number].
GameState _before(int number, int move) =>
    _hands[number - 1].steps[move + 1].before!;

/// That move, a discard, as costly: a knock with another card was better.
(int, String, String, double, double) _missedKnock(
  int number,
  int move, {
  double played = 0.52,
  double better = 0.64,
}) {
  final s = _before(number, move);
  final threw = _hands[number - 1].steps[move + 1].action! as Discard;
  final other = s.hands[0].firstWhere((c) => c != threw.card);
  return (move, threw.id, Knock(other).id, played, better);
}

/// The first and the last discard of hand 1, the last the dearest, and the
/// second one of hand 3.
final _first = _discards(1).first;
final _dearest = _discards(1).last;
final _third = _discards(3).first;
final _reviews = [
  reviewWith(
    after: 0.28,
    cards: 0.05,
    costly: [
      _missedKnock(1, _dearest),
      _missedKnock(1, _first, played: 0.45, better: 0.56),
    ],
  ),
  reviewWith(before: 0.28, after: 0.4, cards: 0.12),
  reviewWith(
    before: 0.4,
    after: 0.55,
    cards: 0.1,
    costly: [_missedKnock(3, _third, played: 0.40, better: 0.45)],
  ),
  reviewWith(before: 0.55, after: 0, cards: -0.5),
];

void main() {
  late MemoryReviewStore store;
  late MemoryGameStore games;
  late List<FakeReviewRun> runs;
  setUp(() {
    store = MemoryReviewStore();
    games = MemoryGameStore();
    runs = [];
  });

  /// Keeps the [reviews] of the first hands of the game.
  Future<void> reviewed(List<HandReview> reviews) async {
    for (final (i, review) in reviews.indexed) {
      await store.add((
        seed: _game.seed,
        handNo: i + 1,
        tips: false,
        review: review,
      ));
    }
  }

  Future<HandReviewer> pump(
    WidgetTester tester,
    Widget Function(HandReviewer reviewer) screen, {
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    final reviewer = fakeReviewer(store: store, runs: runs, batch: 3);
    addTearDown(reviewer.dispose);
    await loadAppFonts(tester);
    setPhoneView(tester, size: size);
    await pumpThemed(tester, screen(reviewer), textScale: textScale);
    await tester.pump();
    await tester.pump();
    return reviewer;
  }

  Future<HandReviewer> showReview(
    WidgetTester tester, {
    SavedGame? game,
    Size size = const Size(390, 844),
    double textScale = 1,
  }) => pump(
    tester,
    (reviewer) => GameReviewScreen(
      game: game ?? _game,
      decisions: const [],
      catalog: builtInCatalog(),
      reviewer: reviewer,
      games: games,
    ),
    size: size,
    textScale: textScale,
  );

  Future<HandReviewer> showReplay(
    WidgetTester tester, {
    int startAt = 0,
    Size size = const Size(390, 844),
    double textScale = 1,
  }) => pump(
    tester,
    (reviewer) => ReplayScreen(
      game: _game,
      decisions: const [],
      catalog: builtInCatalog(),
      reviewer: reviewer,
      startAt: startAt,
    ),
    size: size,
    textScale: textScale,
  );

  /// The step of the replay just before move [move] of hand [number].
  int stepOf(int number, int move) => _hands[number - 1].start + move;

  int movesBefore(int step) =>
      _steps.take(step + 1).where((s) => s.action != null).length;

  void expectAt(int step) => expect(
    find.text('Move ${movesBefore(step)} of ${_game.actions.length}'),
    findsOneWidget,
  );

  Finder rowOf(int number) => find.bySemanticsLabel(RegExp('^Hand $number, '));

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.ensureVisible(f);
    await tester.pump();
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  group('the review of the game', () {
    testWidgets('the sums and a row per hand', (tester) async {
      await reviewed(_reviews);
      await showReview(tester);
      final s = _steps.last.state;
      final winner = s.lastHand!.winner!;
      final scores = s.finalScores!;
      expect(
        find.text(
          '${winner == 0 ? 'You' : 'Level 1 bot'} won '
          '${scores[winner]}–${scores[1 - winner]}',
        ),
        findsOneWidget,
      );
      expect(find.text('What decided it'), findsOneWidget);
      final bars = tester.widget<ReviewBars>(find.byType(ReviewBars));
      expect(bars.cards, closeTo(-0.23, 1e-9));
      expect(bars.moves, closeTo(-0.28, 1e-9));
      // The changes of all hands make −0.5.
      expect(bars.rest, closeTo(0.01, 1e-9));
      expect(find.textContaining('hands checked'), findsNothing);

      for (final (i, (chances, moves)) in [
        ('50% → 28%', '−23%'),
        ('28% → 40%', '–'),
        ('40% → 55%', '−5%'),
        ('55% → 0%', '–'),
      ].indexed) {
        final result = _hands[i].result!;
        final row = rowOf(i + 1);
        for (final text in [
          'Hand ${i + 1}',
          '${result.winner == 0 ? 'You' : 'Level 1 bot'} won '
              '${result.points}',
          chances,
          moves,
        ]) {
          expect(
            find.descendant(of: row, matching: find.text(text)),
            findsOneWidget,
            reason: text,
          );
        }
      }
      expect(runs, isEmpty);
    });

    testWidgets('hands still being checked', (tester) async {
      await reviewed(_reviews.take(1).toList());
      await showReview(tester);
      expect(find.text('1 of 4 hands checked'), findsOneWidget);
      expect(find.text('50% → 28%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNWidgets(3));
      expect(
        tester.widget<ReviewBars>(find.byType(ReviewBars)).moves,
        closeTo(-0.23, 1e-9),
      );

      while (find.text('1 of 4 hands checked').evaluate().isNotEmpty) {
        runs.last.answer(luck: 0.001);
        await tester.pump();
        await tester.pump();
      }
      expect(find.text('2 of 4 hands checked'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
      while (!runs.last.closed) {
        runs.last.answer();
        await tester.pump();
        await tester.pump();
      }
      expect(find.textContaining('hands checked'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('without any review there are no sums', (tester) async {
      await showReview(tester);
      expect(find.text('0 of 4 hands checked'), findsOneWidget);
      expect(find.byType(ReviewBars), findsNothing);
    });

    testWidgets('a hand opens the replay at its dearest move', (tester) async {
      await reviewed(_reviews);
      await showReview(tester);
      await tap(tester, rowOf(1));
      expect(find.text('Hand 1 of 4'), findsOneWidget);
      expectAt(stepOf(1, _dearest));
      expect(find.text('You threw'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Back'));
      await tester.pumpAndSettle();
      // Without a costly move, at its start.
      await tap(tester, rowOf(2));
      expect(find.text('Hand 2 of 4'), findsOneWidget);
      expectAt(_hands[1].start);
    });

    testWidgets('the habit over the last finished games', (tester) async {
      await reviewed(_reviews);
      // Eleven more games, each with one early knock.
      for (var seed = 1; seed <= 11; seed++) {
        await games.addFinished(
          SavedGame(seed: seed, players: ['human', 'level1'], actions: []),
        );
        await store.add((
          seed: seed,
          handNo: 1,
          tips: false,
          review: reviewWith(
            costly: [(4, 'knock, discarding K♦', 'discard 7♦', 0.5, 0.57)],
          ),
        ));
      }
      await games.addFinished(_game);
      await showReview(tester);
      // 3 late knocks in this game, 11 early ones: that is clear enough.
      expect(find.text('You often knock too early'), findsOneWidget);
      expect(
        find.text(
          '11 times in your last 12 games. It cost you about 6% per game.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('without a habit it says nothing of knocks', (tester) async {
      await reviewed(_reviews);
      await games.addFinished(_game);
      await showReview(tester);
      expect(find.textContaining('You often knock'), findsNothing);
    });

    testWidgets('a game that no longer replays says so', (tester) async {
      await showReview(
        tester,
        game: SavedGame(
          seed: 7,
          players: ['human', 'level1'],
          actions: ['gin, discarding K♠'],
        ),
      );
      expect(find.text('This game no longer replays'), findsOneWidget);
    });
  });

  group('the replay', () {
    /// The value read out for [card] in a hand.
    String valueOf(WidgetTester tester, Object card) =>
        tester.getSemantics(find.bySemanticsLabel('$card').first).value;

    testWidgets('the replay marks the played and the better card', (
      tester,
    ) async {
      await reviewed(_reviews);
      await showReplay(tester, startAt: stepOf(1, _dearest));
      final (_, played, better, _, _) = _missedKnock(1, _dearest);
      final threw = (actionFromId(played) as Discard).card;
      final knock = (actionFromId(better) as Knock).discard;
      expect(find.text('You threw $threw · 52% to win'), findsOneWidget);
      expect(
        find.text('Better: knock with $knock · 64% to win'),
        findsOneWidget,
      );
      expect(
        find.text(
          "Judged from what you could see then, not from the bot's cards.",
        ),
        findsOneWidget,
      );
      expect(find.text('You threw'), findsOneWidget);
      expect(find.text('Better'), findsOneWidget);
      expect(valueOf(tester, threw), 'You threw');
      expect(valueOf(tester, knock), 'Better');

      await tester.tap(find.bySemanticsLabel('Step forward'));
      await tester.pump();
      expect(find.textContaining('to win'), findsNothing);
      expect(find.text('You threw'), findsNothing);
      expect(find.text('Better'), findsNothing);
    });

    testWidgets('the same card played and better is marked once', (
      tester,
    ) async {
      final (move, played, _, _, _) = _missedKnock(1, _dearest);
      final threw = (actionFromId(played) as Discard).card;
      await reviewed([
        reviewWith(costly: [(move, played, Knock(threw).id, 0.5, 0.6)]),
      ]);
      await showReplay(tester, startAt: stepOf(1, _dearest));
      expect(find.text('You threw'), findsOneWidget);
      expect(find.text('Better'), findsNothing);
    });

    testWidgets('a review that comes while it is open is marked', (
      tester,
    ) async {
      final reviewer = await showReplay(tester);
      expect(find.bySemanticsLabel('Next costly move'), findsNothing);
      reviewer.add(_game, handNo: 1);
      await tester.pump();
      await tester.pump();
      for (var first = true; !runs.last.closed; first = false) {
        final (:tasks, :answer) = runs.last.asked.last;
        answer.complete([
          for (final (i, _) in tasks.indexed)
            (
              costly: first && i == 0 ? _reviews[0].costly.first : null,
              luck: 0,
            ),
        ]);
        await tester.pump();
        await tester.pump();
      }
      expect(find.bySemanticsLabel('Next costly move'), findsOneWidget);
    });

    testWidgets('the buttons go to the next and the previous costly move', (
      tester,
    ) async {
      await reviewed(_reviews);
      for (final size in [const Size(390, 844), landscapePhone]) {
        await showReplay(tester, size: size);
        final next = find.bySemanticsLabel('Next costly move');
        final previous = find.bySemanticsLabel('Previous costly move');
        expect(
          tester.getSemantics(previous),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
        );
        final stops = [
          stepOf(1, _first),
          stepOf(1, _dearest),
          stepOf(3, _third),
        ];
        for (final stop in stops) {
          await tester.tap(next);
          await tester.pump();
          expectAt(stop);
        }
        expect(
          tester.getSemantics(next),
          isSemantics(isButton: true, hasEnabledState: true, isEnabled: false),
        );
        for (final stop in stops.reversed.skip(1)) {
          await tester.tap(previous);
          await tester.pump();
          expectAt(stop);
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a game without a costly move has no such buttons', (
      tester,
    ) async {
      await reviewed([_reviews[1], _reviews[3]]);
      await showReplay(tester);
      expect(find.byType(ReplayPanel), findsOneWidget);
      expect(find.bySemanticsLabel('Next costly move'), findsNothing);
      expect(find.bySemanticsLabel('Previous costly move'), findsNothing);
    });

    for (final (:size, :insets, :textScale) in landscapeCases) {
      testWidgets('a costly move fits ${size.width.round()}x'
          '${size.height.round()} at text scale $textScale', (tester) async {
        await reviewed(_reviews);
        await showReplay(
          tester,
          startAt: stepOf(1, _dearest),
          size: size,
          textScale: textScale,
        );
        setPhoneView(tester, size: size, insets: insets);
        await tester.pump();
        final hands = _steps[stepOf(1, _dearest)].state.hands;
        expectLandscapeTable(tester, [hands[1], hands[0]]);
        for (final label in ['Previous costly move', 'Next costly move']) {
          expectOnScreen(
            tester,
            find.bySemanticsLabel(label),
            within: find.byType(ReplayPanel),
            tappable: true,
          );
        }
      });
    }
  });

  testWidgets('sideways and with large text nothing overflows', (tester) async {
    await reviewed(_reviews.take(3).toList());
    for (final size in const [
      Size(360, 640),
      landscapePhone,
      Size(640, 360),
      Size(568, 320),
    ]) {
      for (final scale in [1.0, 2.0, 3.0]) {
        await showReview(tester, size: size, textScale: scale);
        expect(tester.takeException(), isNull, reason: '$size $scale');
        await tester.ensureVisible(rowOf(4));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$size $scale');
        await tester.pumpWidget(const SizedBox());

        await showReplay(
          tester,
          startAt: stepOf(1, _dearest),
          size: size,
          textScale: scale,
        );
        expect(tester.takeException(), isNull, reason: '$size $scale');
        for (final label in ['Previous costly move', 'Next costly move']) {
          expect(find.bySemanticsLabel(label), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
      }
    }
  });
}
