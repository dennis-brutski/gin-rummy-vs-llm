import 'dart:convert';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/action_text.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/hand_reviewer.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/participant.dart';
import 'package:gin_app/src/ui/game_review_screen.dart';
import 'package:gin_app/src/ui/replay_panel.dart';
import 'package:gin_app/src/ui/replay_screen.dart';
import 'package:gin_app/src/ui/results_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_review_run.dart';
import 'support/memory_added_models_file.dart';
import 'support/memory_decision_log.dart';
import 'support/phone_view.dart';
import 'support/positions.dart';
import 'support/replay_table_fits.dart';

const _terse = 'terse-0.8b';
const _chatty = 'chatty-2b';

/// A model added by a link; removed in some tests.
const _tiny = ModelInfo(
  id: 'hf://someone/Tiny-GGUF/Tiny.gguf',
  label: 'Tiny',
  uri: 'hf://someone/Tiny-GGUF/Tiny.gguf',
  approxMb: 100,
);

Map<String, Object?> _decision(
  String game,
  int seat,
  int ms, {
  bool valid = true,
  bool fallback = false,
  String? mode,
}) => {
  'type': 'decision',
  'game_id': game,
  'seat': seat,
  'valid': valid,
  'fallback': fallback,
  'latency_ms': {'model': ms, 'total': ms},
  if (mode != null) ...{'mode': mode, 'prompt_version': 'v1'},
};

Map<String, Object?> _game(
  String id,
  List<String> players,
  int winner, {
  List<int> scores = const [100, 20],
}) => {
  'type': 'game',
  'game_id': id,
  'players': players,
  'player_types': [
    for (final p in players)
      p == 'You'
          ? 'human'
          : p.endsWith(' bot')
          ? 'bot'
          : 'local_llm',
  ],
  'winner': winner,
  'final_scores': scores,
  'hands': 5,
};

/// A whole game (seat 0 the human, seat 1 Terse) and the model's decision
/// lines, the reason naming hand and turn.
(SavedGame, List<Map<String, Object?>>) _played() {
  final Position(:seed, :actions) = greedyGame;
  final decisions = [
    for (final ReplayStep(:before, :seat) in replaySteps(seed, actions)!)
      if (before != null && seat == 1)
        {
          ..._decision('$seed', 1, 1000),
          'hand_no': before.handNo,
          'turn': before.history.length,
          'reason': 'why ${before.handNo}/${before.history.length}',
        },
  ];
  final players = ['human', _terse];
  return (SavedGame(seed: seed, players: players, actions: actions), decisions);
}

void main() {
  late MemoryDecisionLog log;
  late MemoryGameStore games;

  setUp(() {
    log = MemoryDecisionLog();
    games = MemoryGameStore();
  });

  void writeLog(List<Map<String, Object?>> lines) => log.addAll(lines);

  /// Opens Results and waits until the log is read.
  Future<void> open(
    WidgetTester tester, {
    double textScale = 1,
    ModelCatalog? catalog,
    HandReviewer? reviewer,
  }) async {
    await pumpThemed(
      tester,
      ResultsScreen(
        reviewer: reviewer,
        games: games,
        log: log,
        catalog: catalog ?? builtInCatalog(),
      ),
      textScale: textScale,
    );
    final loading = find.byType(CircularProgressIndicator);
    for (var i = 0; i < 1000 && loading.evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(loading, findsNothing);
  }

  testWidgets('empty log shows the empty state', (tester) async {
    setPhoneView(tester);
    await open(tester);
    expect(find.text('No finished games yet'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(find.text('No finished games yet'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Export log'));
    await tester.pump();
    expect(log.exports, 0);
    expect(find.text('There is no log to export yet'), findsOneWidget);
  });

  testWidgets('vs you shows how each opponent does against you', (
    tester,
  ) async {
    setPhoneView(tester);
    writeLog([
      _decision('1', 1, 1000),
      _game('1', ['You', _terse], 1),
      _decision('2', 0, 2000, valid: false, fallback: true),
      _game('2', [_terse, 'You'], 0),
      _decision('3', 1, 3000),
      _game('3', ['You', _terse], 0),
      _game('4', ['You', 'Level 1 bot'], 1),
      _game('5', [_chatty, 'Level 1 bot'], 0),
    ]);
    await open(tester);
    expect(find.text('Terse 0.8B'), findsOneWidget);
    // Terse's win rate, and the tab's legal moves in the totals.
    expect(find.text('66.7%'), findsNWidgets(2));
    final ci = wilson(2, 3);
    String pct(double x) => (x * 100).toStringAsFixed(1);
    expect(
      find.bySemanticsLabel(
        'Win rate 66.7%, 95% interval ${pct(ci.lo)}% to ${pct(ci.hi)}%',
      ),
      findsOneWidget,
    );
    expect(
      find.text('2.0 s/move · p95 3.0 s · 66.7% legal · 33.3% fallback'),
      findsOneWidget,
    );
    expect(find.text('3 games'), findsOneWidget);
    // The bot's card has no speed: its moves are not logged.
    expect(find.text('Level 1 bot'), findsOneWidget);
    expect(find.text('1 game'), findsOneWidget);
    expect(find.textContaining('s/move'), findsOneWidget);
    expect(find.textContaining('Chatty'), findsNothing);
  });

  testWidgets('Round robin shows watched games with both sides', (
    tester,
  ) async {
    setPhoneView(tester);
    writeLog([
      _decision('1', 0, 1000),
      _decision('1', 1, 4000),
      _game('1', [_terse, _chatty], 0),
      _game('2', ['You', 'Level 1 bot'], 1),
    ]);
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(find.text('Chatty 2B vs Terse 0.8B'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(
      find.text(
        'Chatty 2B: 4.0 s/move · p95 4.0 s · 100% legal · 0% fallback',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Terse 0.8B: 1.0 s/move · p95 1.0 s · 100% legal · 0% fallback',
      ),
      findsOneWidget,
    );
    expect(find.text('Level 1 bot'), findsNothing);
  });

  testWidgets('export shares the log file', (tester) async {
    setPhoneView(tester);
    writeLog([
      _game('1', ['You', 'Level 1 bot'], 1),
    ]);
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Export log'));
    await tester.pump();
    expect(log.exports, 1);
  });

  testWidgets('a finished game opens its replay with its own reasons', (
    tester,
  ) async {
    setPhoneView(tester);
    final (game, decisions) = _played();
    await games.addFinished(game);
    await games.addFinished(
      SavedGame(seed: 9, players: ['level1', _chatty], actions: const ['pass']),
    );
    writeLog([
      ...decisions,
      _game('${game.seed}', ['You', _terse], 1, scores: [35, 240]),
      _decision('9', 1, 1000),
    ]);
    await open(tester);
    expect(find.text('Level 1 bot vs Chatty 2B'), findsNothing);
    expect(find.text('Terse 0.8B won 240–35 · 5 hands'), findsOneWidget);
    await tester.tap(find.text('You vs Terse 0.8B'));
    await tester.pumpAndSettle();
    final replay = tester.widget<ReplayScreen>(find.byType(ReplayScreen));
    expect(replay.game.seed, game.seed);
    expect(replay.decisions, hasLength(decisions.length));

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(ReplayScreen), findsNothing);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(find.text('Level 1 bot vs Chatty 2B'), findsOneWidget);
  });

  testWidgets('a game with a human opens its review; a match has no such '
      'button', (tester) async {
    setPhoneView(tester, size: const Size(360, 640));
    await loadAppFonts(tester);
    // A game of 0.1.0: nothing was reviewed when it was played.
    final runs = <FakeReviewRun>[];
    final reviewer = fakeReviewer(runs: runs);
    addTearDown(reviewer.dispose);
    final (game, decisions) = _played();
    await games.addFinished(game);
    await games.addFinished(
      SavedGame(
        seed: game.seed,
        players: ['level1', _chatty],
        actions: game.actions,
      ),
    );
    writeLog(decisions);
    final review = find.bySemanticsLabel(RegExp('^Review of the game '));
    for (final textScale in [2.0, 1.0]) {
      await open(tester, reviewer: reviewer, textScale: textScale);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(review);
      await tester.pump();
      expectOnScreen(tester, review, tappable: true);
    }
    expect(runs, isEmpty);

    await tester.tap(review);
    await tester.pumpAndSettle();
    final screen = tester.widget<GameReviewScreen>(
      find.byType(GameReviewScreen),
    );
    expect(screen.game, same(game));
    expect(screen.decisions, hasLength(decisions.length));
    expect(find.text('0 of 4 hands checked'), findsOneWidget);
    for (var hand = 1; hand <= 4; hand++) {
      runs.last.answer();
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('hands checked'), findsNothing);
    expect(find.text('No costly move found'), findsNothing);
    expect(find.text('–'), findsNWidgets(4));

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    // The rest of the row still opens the replay.
    await tester.tap(find.text('You vs Terse 0.8B'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ReplayScreen>(find.byType(ReplayScreen)).reviewer,
      same(reviewer),
    );
    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();

    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(find.text('Level 1 bot vs Chatty 2B'), findsOneWidget);
    expect(review, findsNothing);
  });

  testWidgets('an added model is named by its label', (tester) async {
    setPhoneView(tester);
    final catalog = builtInCatalog();
    await catalog.add(_tiny);
    final (game, decisions) = _played();
    await games.addFinished(
      SavedGame(
        seed: game.seed,
        players: ['human', _tiny.id],
        actions: game.actions,
      ),
    );
    writeLog([
      ...decisions,
      _game('${game.seed}', ['You', _tiny.id], 1, scores: [35, 240]),
    ]);
    await open(tester, catalog: catalog);
    expect(find.text('You vs Tiny'), findsOneWidget);
    expect(find.text('Tiny won 240–35 · 5 hands'), findsOneWidget);
  });

  testWidgets('a game naming a model no longer in the catalog shows its id', (
    tester,
  ) async {
    setPhoneView(tester);
    final (game, decisions) = _played();
    await games.addFinished(
      SavedGame(
        seed: game.seed,
        players: ['human', _tiny.id],
        actions: game.actions,
      ),
    );
    writeLog([
      ...decisions,
      _game('${game.seed}', ['You', _tiny.id], 1, scores: [35, 240]),
    ]);
    await open(tester);
    expect(find.text('You vs ${_tiny.id}'), findsOneWidget);
    expect(find.text('${_tiny.id} won 240–35 · 5 hands'), findsOneWidget);
    expect(find.text(_tiny.id), findsOneWidget);

    await tester.tap(find.text('You vs ${_tiny.id}'));
    await tester.pumpAndSettle();
    expect(find.byType(ReplayScreen), findsOneWidget);
    expect(find.text(_tiny.id), findsWidgets);
    await tester.tap(find.bySemanticsLabel('Step forward'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a move logged twice counts once in the totals', (tester) async {
    setPhoneView(tester);
    final move = {'hand_no': 1, 'turn': 1};
    writeLog([
      {..._decision('1', 1, 9000, valid: false, fallback: true), ...move},
      {..._decision('1', 1, 1000), ...move},
      _game('1', ['You', _terse], 1),
    ]);
    await open(tester);
    expect(
      find.text('1.0 s/move · p95 1.0 s · 100% legal · 0% fallback'),
      findsOneWidget,
    );
    // The win rate and the totals' legal moves; then their fallbacks.
    expect(find.text('100%'), findsNWidgets(2));
    expect(find.text('0'), findsOneWidget);
  });

  testWidgets('each model shows its settings above its speed', (tester) async {
    setPhoneView(tester);
    writeLog([
      _decision('1', 1, 1000, mode: 'json_reason'),
      _game('1', ['You', _terse], 1),
      _game('2', ['You', 'Level 1 bot'], 1),
      _decision('3', 0, 2000, mode: 'json_reason'),
      _decision('3', 1, 3000, mode: 'json_reason'),
      _decision('3', 1, 3000, mode: 'json_action'),
      _game('3', [_terse, _chatty], 0),
      _decision('4', 0, 4000, mode: 'score'),
      _game('4', [_chatty, 'Level 1 bot'], 0),
    ]);
    await open(tester);

    /// The texts of the cards that are settings or speed, from the top.
    List<String> lines() => [
      for (final t in tester.widgetList<Text>(find.byType(Text)))
        if (t.data!.contains(RegExp('prompt|settings|s/move')))
          t.data!.split(' · p95').first,
    ];
    // The bot has no line on either tab.
    expect(lines(), ['With reason · prompt v1', '1.0 s/move']);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(lines(), [
      'Chatty 2B: Mixed settings',
      'Chatty 2B: 3.0 s/move',
      'Terse 0.8B: With reason · prompt v1',
      'Terse 0.8B: 2.0 s/move',
      'Chatty 2B: Score · prompt v1',
      'Chatty 2B: 4.0 s/move',
    ]);
  });

  testWidgets('results fit 360x640 at text scale 1.3', (tester) async {
    setPhoneView(tester, size: const Size(360, 640));
    await games.addFinished(_played().$1);
    writeLog([
      _decision('1', 0, 1000, mode: 'json_reason'),
      _decision('1', 1, 4000, valid: false, mode: 'json_action'),
      _game('1', [_terse, _chatty], 0),
      _decision('2', 1, 1000, mode: 'json_reason'),
      _game('2', ['You', _terse], 1),
    ]);
    await open(tester, textScale: 1.3);
    expect(tester.takeException(), isNull);
    expect(find.text('With reason · prompt v1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Chatty 2B: Action only · prompt v1'), findsOneWidget);
  });

  group('replay', () {
    Future<void> show(
      WidgetTester tester,
      SavedGame game,
      List<Map<String, Object?>> decisions, {
      Size size = const Size(390, 844),
      double textScale = 1,
      int startAt = 0,
    }) async {
      setPhoneView(tester, size: size);
      final log = await parseDecisionLog(
        Stream.fromIterable(decisions.map(jsonEncode)),
      );
      await pumpThemed(
        tester,
        ReplayScreen(
          game: game,
          decisions: log.whereType<LoggedDecision>().toList(),
          catalog: builtInCatalog(),
          startAt: startAt,
        ),
        textScale: textScale,
      );
    }

    Future<void> step(WidgetTester tester, String label) async {
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pump();
    }

    void expectHands(GameState s) {
      for (final card in [...s.hands[0], ...s.hands[1]]) {
        expect(find.bySemanticsLabel('$card'), findsWidgets, reason: '$card');
      }
    }

    testWidgets('replay opens at the step it is given', (tester) async {
      final (game, decisions) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      final second = steps.indexWhere((s) => s.state.handNo == 2) + 3;
      await show(tester, game, decisions, startAt: second);
      expect(find.text('Hand 2 of 4'), findsOneWidget);
      expectHands(steps[second].state);
      await step(tester, 'Step back');
      expectHands(steps[second - 1].state);
    });

    testWidgets('replay steps forward and back', (tester) async {
      final (game, decisions) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      final total = game.actions.length;
      await show(tester, game, decisions);
      expect(find.text('Hand 1 of 4'), findsOneWidget);
      expect(find.text('Move 0 of $total'), findsOneWidget);
      expectHands(steps[0].state);
      // Nothing before the deal.
      await step(tester, 'Step back');
      expect(find.text('Move 0 of $total'), findsOneWidget);

      for (var i = 1; i <= 4; i++) {
        await step(tester, 'Step forward');
        expect(find.text('Move $i of $total'), findsOneWidget);
        expectHands(steps[i].state);
        final turn = steps[i].before!.history.length;
        expect(
          find.textContaining('why 1/$turn'),
          steps[i].seat == 1 ? findsOneWidget : findsNothing,
        );
      }
      await step(tester, 'Step back');
      expect(find.text('Move 3 of $total'), findsOneWidget);
      expectHands(steps[3].state);
    });

    testWidgets('replay says when a card is taken from the discard', (
      tester,
    ) async {
      final (game, decisions) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      final at = steps.indexWhere((s) => s.action is TakeDiscard);
      final card = (steps[at].action! as TakeDiscard).card;
      await show(tester, game, decisions);
      for (var i = 0; i < at; i++) {
        await step(tester, 'Step forward');
      }
      expect(
        find.textContaining('Took $card from the discard.'),
        findsOneWidget,
      );
      expect(
        describeAction(TakeUpcard(card)),
        'Took the upcard $card from the discard.',
      );
    });

    testWidgets('a small game replays into the next hand and to its end', (
      tester,
    ) async {
      // One short hand, then the first move of the next.
      final game = SavedGame(
        seed: knockedHand.seed,
        players: ['human', _terse],
        actions: [...knockedHand.actions, 'pass'],
      );
      final steps = replaySteps(game.seed, game.actions)!;
      final total = game.actions.length;
      await show(tester, game, const []);
      var moves = 0;
      for (final (i, s) in steps.indexed) {
        if (i > 0) await step(tester, 'Step forward');
        if (s.action != null) moves++;
        expect(find.text('Hand ${s.state.handNo} of 2'), findsOneWidget);
        expect(find.text('Move $moves of $total'), findsOneWidget);
        final (:move, :reason) = describeStep(s, [
          for (final id in game.players)
            Participant.fromId(id, builtInCatalog()),
        ]);
        expect(find.textContaining(move), findsOneWidget);
        expect(find.text('No reason given'), findsNothing);
      }
      expect(moves, total);
      expect(steps.last.state.handNo, 2);
      // Nothing after the end.
      await step(tester, 'Step forward');
      expect(tester.takeException(), isNull);
      expect(find.text('Hand 2 of 2'), findsOneWidget);
      expect(find.text('Move $total of $total'), findsOneWidget);
    });

    testWidgets("a model's move may take all the lines it needs", (
      tester,
    ) async {
      final (game, decisions) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      await show(tester, game, decisions);
      for (var n = steps.indexWhere((s) => s.seat == 1); n > 0; n--) {
        await step(tester, 'Step forward');
      }
      final move = tester.widget<Text>(find.textContaining('Terse 0.8B: '));
      expect(move.maxLines, isNull);
    });

    testWidgets('a model move without a logged reason shows no reason line', (
      tester,
    ) async {
      final (game, _) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      await show(tester, game, const []);
      final i = steps.indexWhere((s) => s.seat == 1);
      for (var n = 0; n < i; n++) {
        expect(find.text('No reason given'), findsNothing);
        await step(tester, 'Step forward');
      }
      expect(find.textContaining('Terse 0.8B: '), findsOneWidget);
      expect(find.text('No reason given'), findsNothing);
    });

    testWidgets('a game that no longer replays says so', (tester) async {
      await show(
        tester,
        SavedGame(
          seed: 5,
          players: ['human', 'level1'],
          actions: const ['bogus'],
        ),
        const [],
      );
      expect(find.text('This game no longer replays'), findsOneWidget);
      expect(find.textContaining('Hand '), findsNothing);
    });

    testWidgets('replay fits 360x640 at text scale 1.3', (tester) async {
      final (game, decisions) = _played();
      await show(
        tester,
        game,
        decisions,
        size: const Size(360, 640),
        textScale: 1.3,
      );
      for (var i = 0; i < 12; i++) {
        await step(tester, 'Step forward');
      }
      expect(tester.takeException(), isNull);
    });

    final ring = find.byKey(const ValueKey('arranged-hand-new-ring'));

    /// The cards read out as new.
    List<String> newCards(WidgetTester tester) => [
      for (final card in fullDeck())
        for (final e in find.bySemanticsLabel('$card').evaluate())
          if (tester.getSemantics(find.byWidget(e.widget)).value == 'New')
            '$card',
    ];

    /// Shows [game] after [at] steps.
    Future<void> showAt(
      WidgetTester tester,
      SavedGame game,
      int at, {
      List<Map<String, Object?>> decisions = const [],
      Size size = const Size(411, 840),
      double textScale = 1,
    }) async {
      await show(tester, game, decisions, size: size, textScale: textScale);
      for (var i = 0; i < at; i++) {
        await step(tester, 'Step forward');
      }
    }

    /// How far anything on the screen scrolls.
    Iterable<double> scrollExtents(WidgetTester tester) => [
      for (final s in tester.stateList<ScrollableState>(
        find.byType(Scrollable),
      ))
        s.position.maxScrollExtent,
    ];

    void expectControlsVisible(WidgetTester tester, Size size) {
      for (final label in [
        'Back',
        'Start of hand',
        'Step back',
        'Step forward',
        'End of hand',
      ]) {
        final r = tester.getRect(find.bySemanticsLabel(label));
        expect((Offset.zero & size).expandToInclude(r), Offset.zero & size);
        expect(r.height, greaterThanOrEqualTo(44), reason: label);
      }
      final hands = find.widgetWithText(OutlinedButton, 'Hand 1 of 4');
      expect(tester.getSize(hands).height, greaterThanOrEqualTo(44));
    }

    testWidgets('both hands in two rows fit a phone without scrolling', (
      tester,
    ) async {
      final (game, decisions) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      final at = steps.indexWhere(
        (s) => s.seat == 1 && s.state.hands[1].length == 11,
      );
      await showAt(tester, game, at, decisions: decisions);
      expect(tester.takeException(), isNull);
      expect(scrollExtents(tester), everyElement(0));
      const screen = Rect.fromLTWH(0, 0, 411, 840);
      final hands = steps[at].state.hands;
      final rects = [
        for (final hand in hands)
          [for (final c in hand) tester.getRect(find.bySemanticsLabel('$c'))],
      ];
      for (final hand in rects) {
        expect({for (final r in hand) r.top}, hasLength(2));
        for (final r in hand) {
          expect(r.width, 52);
          expect(screen.expandToInclude(r), screen);
        }
      }
      for (final pile in [
        find.bySemanticsLabel('Stock, ${steps[at].state.stock.length} cards'),
        find.bySemanticsLabel(RegExp('^Discard pile, ')),
      ]) {
        final r = tester.getRect(pile);
        for (final top in rects[1]) {
          expect(r.top, greaterThanOrEqualTo(top.bottom));
        }
        for (final bottom in rects[0]) {
          expect(r.bottom, lessThanOrEqualTo(bottom.top));
        }
      }
      expect(
        find.text('Stock · ${steps[at].state.stock.length}'),
        findsOneWidget,
      );
      for (final hand in hands) {
        expect(
          find.text('Deadwood ${bestMelds(hand).deadwoodPoints}'),
          findsOneWidget,
        );
      }
      expectControlsVisible(tester, screen.size);
    });

    testWidgets('the human is at the bottom in either seat', (tester) async {
      for (final players in [
        ['human', _terse],
        [_terse, 'human'],
      ]) {
        final game = SavedGame(
          seed: greedyGame.seed,
          players: players,
          actions: greedyGame.actions,
        );
        await showAt(tester, game, 0);
        final you = tester.getRect(find.text('You'));
        expect(
          tester.getRect(find.text('Terse 0.8B')).top,
          lessThan(you.top),
        );
        for (final c in newGame(game.seed).hands[players.indexOf('human')]) {
          expect(
            tester.getRect(find.bySemanticsLabel('$c')).top,
            greaterThan(you.top),
          );
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('two AIs: seat 0 at the top, each in its colour', (
      tester,
    ) async {
      final game = SavedGame(
        seed: greedyGame.seed,
        players: const [_chatty, _terse],
        actions: greedyGame.actions,
      );
      await showAt(tester, game, 0);
      expect(
        tester.getRect(find.text('Chatty 2B')).top,
        lessThan(tester.getRect(find.text('Terse 0.8B')).top),
      );
      final icons = tester
          .widgetList<Icon>(find.byIcon(Icons.smart_toy_outlined))
          .map((i) => i.color);
      expect(icons, [AppColors.amber, AppColors.teal]);
    });

    testWidgets('a drawn card is marked New until the next move', (
      tester,
    ) async {
      final (game, _) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      await showAt(tester, game, 0);
      final kinds = <Type>{};
      for (var i = 0; i < steps.length; i++) {
        if (i > 0) await step(tester, 'Step forward');
        final (:card, :kind) = switch (steps[i].action) {
          DrawStock() => (
            card: steps[i].before!.stock.last,
            kind: DrawStock as Type?,
          ),
          TakeDiscard(:final card) => (card: card, kind: TakeDiscard),
          TakeUpcard(:final card) => (card: card, kind: TakeUpcard),
          _ => (card: null, kind: null),
        };
        if (kind != null && !kinds.add(kind)) continue;
        expect(newCards(tester), card == null ? isEmpty : ['$card']);
        final marks = card == null ? findsNothing : findsOneWidget;
        expect(ring, marks);
        expect(find.text('New'), marks);
      }
      expect(kinds, {DrawStock, TakeDiscard, TakeUpcard});
    });

    testWidgets('a long reason scrolls inside the panel only', (tester) async {
      final (game, decisions) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      final at = steps.indexWhere((s) => s.seat == 1);
      decisions.first['reason'] = 'because ' * 200;
      await showAt(tester, game, at, decisions: decisions);
      expect(tester.takeException(), isNull);
      expect(scrollExtents(tester).where((e) => e > 0), hasLength(1));
      final hand = find.bySemanticsLabel('${steps[at].state.hands[1].first}');
      final before = tester.getRect(hand);
      final reason = find.textContaining('because');
      final top = tester.getRect(reason).top;
      await tester.dragFrom(
        tester.getRect(find.bySemanticsLabel(RegExp('^Stock, '))).center +
            const Offset(180, 0),
        const Offset(0, -60),
      );
      await tester.pump();
      expect(tester.getRect(reason).top, lessThan(top));
      expect(tester.getRect(hand), before);
    });

    testWidgets('the end of a hand says in full who won it', (tester) async {
      final (game, _) = _played();
      await showAt(tester, game, 0);
      await step(tester, 'End of hand');
      final move = tester.widget<Text>(find.textContaining(' points.'));
      expect(move.maxLines, isNull);
    });

    testWidgets('a move that needs more than two lines is shown whole', (
      tester,
    ) async {
      final at = replaySteps(
        greedyGame.seed,
        greedyGame.actions,
      )!.indexWhere((s) => s.seat == 1);
      for (final (model, textScale) in [(_tiny.id, 1.0), (_terse, 1.3)]) {
        final game = SavedGame(
          seed: greedyGame.seed,
          players: ['human', model],
          actions: greedyGame.actions,
        );
        await showAt(tester, game, at, textScale: textScale);
        final name = builtInCatalog().label(model);
        final move = tester.widget<Text>(find.textContaining('$name: '));
        expect(move.maxLines, isNull, reason: model);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a taken upcard is told in full on a narrow phone', (
      tester,
    ) async {
      final steps = replaySteps(greedyGame.seed, greedyGame.actions)!;
      final at = steps.indexWhere((s) => s.action is TakeUpcard);
      final seat = steps[at].seat!;
      for (final model in [_terse, _chatty, 'level2']) {
        final game = SavedGame(
          seed: greedyGame.seed,
          players: [for (var i = 0; i < 2; i++) i == seat ? model : 'human'],
          actions: greedyGame.actions,
        );
        await showAt(tester, game, at, size: const Size(360, 780));
        final move = tester.renderObject<RenderParagraph>(
          find.textContaining(' from the discard.'),
        );
        expect(move.didExceedMaxLines, isFalse, reason: model);
        expect(tester.takeException(), isNull, reason: model);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('start and end of hand go through the hands', (tester) async {
      final (game, _) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      final total = game.actions.length;
      final ends = [
        for (final (i, s) in steps.indexed)
          if (i > 0 && s.action == null) i - 1,
        steps.length - 1,
      ];
      int moves(int at) =>
          steps.take(at + 1).where((s) => s.action != null).length;
      bool enabled(String label) =>
          tester
              .widget<IconButton>(
                find.descendant(
                  of: find.bySemanticsLabel(label),
                  matching: find.byType(IconButton),
                ),
              )
              .onPressed !=
          null;
      void expectAt(int hand, int at) {
        expect(find.text('Hand $hand of 4'), findsOneWidget);
        expect(find.text('Move ${moves(at)} of $total'), findsOneWidget);
      }

      await showAt(tester, game, 0);
      expect(enabled('Start of hand'), isFalse);
      expect(enabled('Step back'), isFalse);
      await step(tester, 'Step forward');
      await step(tester, 'Step forward');
      await step(tester, 'Start of hand');
      expectAt(1, 0);
      for (final (i, end) in ends.indexed) {
        expect(enabled('End of hand'), isTrue);
        await step(tester, 'End of hand');
        expectAt(i + 1, end);
      }
      expect(enabled('End of hand'), isFalse);
      expect(enabled('Step forward'), isFalse);
      expect(find.textContaining(' Hand to '), findsOneWidget);
      for (var hand = 4; hand >= 1; hand--) {
        expect(enabled('Start of hand'), isTrue);
        await step(tester, 'Start of hand');
        expect(find.text('Hand $hand is dealt.'), findsOneWidget);
      }
      expect(enabled('Start of hand'), isFalse);
    });

    testWidgets('a control can be used by a screen reader', (tester) async {
      final (game, _) = _played();
      await showAt(tester, game, 0);
      expect(
        tester.getSemantics(find.bySemanticsLabel('End of hand')),
        isSemantics(
          label: 'End of hand',
          isButton: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
    });

    Future<void> openList(WidgetTester tester, String button) async {
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      expect(find.text('Choose a hand'), findsOneWidget);
    }

    testWidgets('the list shows every hand and opens the one chosen', (
      tester,
    ) async {
      final (game, _) = _played();
      final steps = replaySteps(game.seed, game.actions)!;
      final ends = [
        for (final s in steps)
          if (s.state.phase == Phase.handOver ||
              s.state.phase == Phase.gameOver)
            s.state,
      ];
      await showAt(tester, game, 0);
      await step(tester, 'End of hand');
      await step(tester, 'End of hand');
      await openList(tester, 'Hand 2 of 4');
      for (final s in ends) {
        final r = s.lastHand!;
        final won =
            '${r.winner == 0 ? 'You' : 'Terse 0.8B'} won ${r.points}'
            '${s.handNo == 4 ? ' and the game' : ''}';
        final row = find.bySemanticsLabel(
          'Hand ${s.handNo}, $won, '
          'You ${s.scores[0]}, Terse 0.8B ${s.scores[1]}',
        );
        expect(row, findsOneWidget);
        expect(tester.getSize(row).height, greaterThanOrEqualTo(44));
        expect(
          tester.getSemantics(row),
          isSemantics(
            isButton: true,
            hasTapAction: true,
            isSelected: s.handNo == 2,
          ),
        );
        expect(
          find.descendant(of: row, matching: find.byIcon(Icons.check_rounded)),
          s.handNo == 2 ? findsOneWidget : findsNothing,
        );
      }
      await tester.tap(find.text('Hand 4'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a hand'), findsNothing);
      expect(find.text('Hand 4 of 4'), findsOneWidget);
      expect(find.text('Hand 4 is dealt.'), findsOneWidget);
      expectHands(steps.lastWhere((s) => s.action == null).state);
    });

    testWidgets('the list tells two players of the same name apart', (
      tester,
    ) async {
      final game = SavedGame(
        seed: greedyGame.seed,
        players: const [_terse, _terse],
        actions: greedyGame.actions,
      );
      final ends = [
        for (final s in replaySteps(game.seed, game.actions)!)
          if (s.state.phase == Phase.handOver ||
              s.state.phase == Phase.gameOver)
            s.state,
      ];
      await showAt(tester, game, 0);
      await openList(tester, 'Hand 1 of 4');
      for (final s in ends) {
        final r = s.lastHand!;
        final won =
            'Terse 0.8B (seat ${r.winner! + 1}) won ${r.points}'
            '${s.handNo == 4 ? ' and the game' : ''}';
        final score =
            'Terse 0.8B (seat 1) ${s.scores[0]}, '
            'Terse 0.8B (seat 2) ${s.scores[1]}';
        expect(find.text(won), findsWidgets);
        expect(find.text(score), findsOneWidget);
        expect(
          find.bySemanticsLabel('Hand ${s.handNo}, $won, $score'),
          findsOneWidget,
        );
      }
    });

    testWidgets('a drawn hand is listed as a draw, the score unchanged', (
      tester,
    ) async {
      // A knocked hand, then one in which both only draw and discard.
      final ids = [...knockedHand.actions];
      var s = nextHand(knockedHand.state);
      while (s.phase != Phase.handOver) {
        final action = switch (s.phase) {
          Phase.upcard => const PassUpcard(),
          Phase.draw => const DrawStock(),
          _ => Discard(s.hands[s.turn].last),
        };
        ids.add(action.id);
        s = apply(s, action);
      }
      expect(s.lastHand!.winner, isNull);
      expect(s.scores, knockedHand.state.scores);
      final game = SavedGame(
        seed: knockedHand.seed,
        players: ['human', _terse],
        actions: ids,
      );
      await showAt(tester, game, 0);
      await openList(tester, 'Hand 1 of 2');
      final score = 'You ${s.scores[0]}, Terse 0.8B ${s.scores[1]}';
      expect(find.text('Draw'), findsOneWidget);
      expect(find.text(score), findsNWidgets(2));
      expect(find.bySemanticsLabel('Hand 2, Draw, $score'), findsOneWidget);
    });

    testWidgets('cards get narrower before a small screen scrolls', (
      tester,
    ) async {
      final (game, _) = _played();
      final card = newGame(game.seed).hands[0].first;
      for (final (height, width, scrolls) in [
        (840.0, 52.0, false),
        (730.0, 46.0, false),
        (700.0, 40.0, false),
        (600.0, 40.0, true),
      ]) {
        await showAt(tester, game, 0, size: Size(411, height));
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.bySemanticsLabel('$card')).width,
          width,
          reason: '$height',
        );
        expect(
          scrollExtents(tester).any((e) => e > 0),
          scrolls,
          reason: '$height',
        );
        expectControlsVisible(tester, Size(411, height));
      }
    });

    testWidgets('replay and its list fit small screens and large text', (
      tester,
    ) async {
      final (game, decisions) = _played();
      const size = Size(360, 640);
      for (final scale in [1.3, 2.0, 3.0]) {
        await showAt(
          tester,
          game,
          2,
          decisions: decisions,
          size: size,
          textScale: scale,
        );
        expect(tester.takeException(), isNull, reason: '$scale');
        expectControlsVisible(tester, size);
        await openList(tester, 'Hand 1 of 4');
        expect(tester.takeException(), isNull, reason: '$scale');
        await tester.pumpWidget(const SizedBox());
      }
    });

    group('in landscape', () {
      const controls = [
        'Back',
        'Start of hand',
        'Step back',
        'Step forward',
        'End of hand',
      ];

      for (final (:size, :insets, :textScale) in landscapeCases) {
        testWidgets('10 and 11 cards and all controls fit '
            '${size.width.round()}x${size.height.round()} at text scale '
            '$textScale', (tester) async {
          await loadAppFonts(tester);
          final (game, decisions) = _played();
          final steps = replaySteps(game.seed, game.actions)!;
          final at = steps.indexWhere(
            (s) => s.seat == 1 && s.state.hands[1].length == 11,
          );
          await showAt(
            tester,
            game,
            at,
            decisions: decisions,
            size: size,
            textScale: textScale,
          );
          setPhoneView(tester, size: size, insets: insets);
          await tester.pump();

          final hands = steps[at].state.hands;
          final width = expectLandscapeTable(tester, [hands[1], hands[0]]);
          if (size == landscapePhone) expect(width, 62);
          for (final label in controls) {
            final f = find.bySemanticsLabel(label);
            expectOnScreen(tester, f, tappable: true);
            // They are in the top bar.
            expect(
              tester.getRect(f).bottom,
              lessThan(tester.getRect(find.byType(ReplayPanel)).top),
            );
          }
          expectOnScreen(
            tester,
            find.widgetWithText(OutlinedButton, 'Hand 1 of 4'),
            tappable: true,
          );
          expectOnScreen(tester, find.textContaining(RegExp(r'^Move \d+ of ')));
        });
      }

      testWidgets('a long reason scrolls inside the panel only', (
        tester,
      ) async {
        final (game, decisions) = _played();
        final steps = replaySteps(game.seed, game.actions)!;
        final at = steps.indexWhere((s) => s.seat == 1);
        decisions.first['reason'] = 'because ' * 200;
        await showAt(
          tester,
          game,
          at,
          decisions: decisions,
          size: landscapePhone,
        );
        final hands = steps[at].state.hands;
        expectLandscapeTable(tester, [hands[1], hands[0]]);
        expect(scrollExtents(tester).where((e) => e > 0), hasLength(1));
        final stock = tester.getRect(find.bySemanticsLabel(RegExp('^Stock, ')));
        final reason = find.textContaining('because');
        final top = tester.getRect(reason).top;
        expect(top, greaterThan(stock.bottom));
        await tester.dragFrom(
          stock.bottomLeft + const Offset(10, 60),
          const Offset(0, -60),
        );
        await tester.pump();
        expect(tester.getRect(reason).top, lessThan(top));
      });

      testWidgets('the step buttons keep their place from move to move', (
        tester,
      ) async {
        await loadAppFonts(tester);
        final (game, _) = _played();
        await showAt(tester, game, 9, size: landscapePhone);
        final back = find.bySemanticsLabel('Step back');
        final before = tester.getRect(back);
        await step(tester, 'Step forward');
        expect(find.textContaining('Move 10 of '), findsOneWidget);
        expect(tester.getRect(back), before);
      });

      testWidgets('a small window and large text do not overflow', (
        tester,
      ) async {
        final (game, decisions) = _played();
        for (final size in const [Size(568, 320), Size(480, 270)]) {
          for (final scale in [1.0, 3.0]) {
            await showAt(
              tester,
              game,
              2,
              decisions: decisions,
              size: size,
              textScale: scale,
            );
            expect(tester.takeException(), isNull, reason: '$size $scale');
            await tester.pumpWidget(const SizedBox());
          }
        }
      });

      testWidgets('turning the phone keeps the step shown', (tester) async {
        final (game, _) = _played();
        await showAt(tester, game, 5);
        final shown = find.text('Move 5 of ${game.actions.length}');
        expect(shown, findsOneWidget);
        setPhoneView(tester, size: landscapePhone, insets: landscapeInsets);
        await tester.pump();
        expect(shown, findsOneWidget);
        final hands = replaySteps(game.seed, game.actions)![5].state.hands;
        expectLandscapeTable(tester, [hands[1], hands[0]]);
        setPhoneView(tester);
        await tester.pump();
        expect(shown, findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('a game that no longer replays says so', (tester) async {
        final game = SavedGame(
          seed: 7,
          players: ['human', _terse],
          actions: ['gin, discarding K♠'],
        );
        await show(tester, game, const [], size: landscapePhone);
        expect(tester.takeException(), isNull);
        expect(find.text('This game no longer replays'), findsOneWidget);
      });
    });
  });
}
