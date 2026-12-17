import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/ui/action_text.dart';
import 'package:gin_app/src/ui/replay_screen.dart';
import 'package:gin_app/src/ui/results_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_device_services.dart';
import 'support/memory_added_models_file.dart';

const _qwen = 'qwen3.5-0.8b';
const _gemma = 'gemma-4-e2b';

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

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// A whole game (seat 0 the human, seat 1 Qwen) and the model's decision
/// lines, the reason naming hand and turn.
Future<(SavedGame, List<Map<String, Object?>>)> _played() async {
  final ids = <String>[];
  final decisions = <Map<String, Object?>>[];
  await playGame(
    [GreedyPlayer(), GreedyPlayer()],
    2,
    onDecision: (before, seat, _, d) {
      ids.add(d.action.id);
      if (seat != 1) return;
      decisions.add({
        ..._decision('2', seat, 1000),
        'hand_no': before.handNo,
        'turn': before.history.length,
        'reason': 'why ${before.handNo}/${before.history.length}',
      });
    },
  );
  final game = SavedGame(seed: 2, players: ['human', _qwen], actions: ids);
  return (game, decisions);
}

void main() {
  late FakeDeviceServices device;
  late MemoryGameStore games;

  setUp(() {
    device = FakeDeviceServices();
    games = MemoryGameStore();
  });
  tearDown(() => device.dispose());

  File log() => File('${device.dir.path}/decisions.jsonl');

  void writeLog(List<Map<String, Object?>> lines) => log().writeAsStringSync(
    [for (final l in lines) jsonEncode(l)].join('\n'),
  );

  /// Opens Results and waits until the log, a real file, is read.
  Future<void> open(
    WidgetTester tester, {
    double textScale = 1,
    ModelCatalog? catalog,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: ResultsScreen(
          games: games,
          device: device,
          catalog: catalog ?? builtInCatalog(),
        ),
      ),
    );
    final loading = find.byType(CircularProgressIndicator);
    for (var i = 0; i < 1000 && loading.evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(loading, findsNothing);
  }

  testWidgets('empty log shows the empty state', (tester) async {
    _size(tester, const Size(390, 844));
    await open(tester);
    expect(find.text('No finished games yet'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(find.text('No finished games yet'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Export log'));
    await tester.pump();
    expect(device.shared, isEmpty);
    expect(find.text('There is no log to export yet'), findsOneWidget);
  });

  testWidgets('vs you shows how each opponent does against you', (
    tester,
  ) async {
    _size(tester, const Size(390, 844));
    writeLog([
      _decision('1', 1, 1000),
      _game('1', ['You', _qwen], 1),
      _decision('2', 0, 2000, valid: false, fallback: true),
      _game('2', [_qwen, 'You'], 0),
      _decision('3', 1, 3000),
      _game('3', ['You', _qwen], 0),
      _game('4', ['You', 'Greedy bot'], 1),
      _game('5', [_gemma, 'Greedy bot'], 0),
    ]);
    await open(tester);
    expect(find.text('Qwen3.5 0.8B'), findsOneWidget);
    // Qwen's win rate, and the tab's legal moves in the totals.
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
    expect(find.text('Greedy bot'), findsOneWidget);
    expect(find.text('1 game'), findsOneWidget);
    expect(find.textContaining('s/move'), findsOneWidget);
    expect(find.textContaining('Gemma'), findsNothing);
  });

  testWidgets('Round robin shows watched games with both sides', (
    tester,
  ) async {
    _size(tester, const Size(390, 844));
    writeLog([
      _decision('1', 0, 1000),
      _decision('1', 1, 4000),
      _game('1', [_qwen, _gemma], 0),
      _game('2', ['You', 'Greedy bot'], 1),
    ]);
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(find.text('Gemma 4 E2B vs Qwen3.5 0.8B'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(
      find.text(
        'Gemma 4 E2B: 4.0 s/move · p95 4.0 s · 100% legal · 0% fallback',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Qwen3.5 0.8B: 1.0 s/move · p95 1.0 s · 100% legal · 0% fallback',
      ),
      findsOneWidget,
    );
    expect(find.text('Greedy bot'), findsNothing);
  });

  testWidgets('export shares the log file', (tester) async {
    _size(tester, const Size(390, 844));
    writeLog([
      _game('1', ['You', 'Greedy bot'], 1),
    ]);
    await open(tester);
    await tester.tap(find.bySemanticsLabel('Export log'));
    await tester.pump();
    expect(device.shared.single.path, log().path);
  });

  testWidgets('a finished game opens its replay with its own reasons', (
    tester,
  ) async {
    _size(tester, const Size(390, 844));
    final (game, decisions) = await _played();
    await games.addFinished(game);
    await games.addFinished(
      SavedGame(seed: 9, players: ['greedy', _gemma], actions: const ['pass']),
    );
    writeLog([
      ...decisions,
      _game('2', ['You', _qwen], 1, scores: [35, 240]),
      _decision('9', 1, 1000),
    ]);
    await open(tester);
    expect(find.text('Greedy bot vs Gemma 4 E2B'), findsNothing);
    expect(find.text('Qwen3.5 0.8B won 240–35 · 5 hands'), findsOneWidget);
    await tester.tap(find.text('You vs Qwen3.5 0.8B'));
    await tester.pumpAndSettle();
    final replay = tester.widget<ReplayScreen>(find.byType(ReplayScreen));
    expect(replay.game.seed, 2);
    expect(replay.decisions, hasLength(decisions.length));

    await tester.tap(find.bySemanticsLabel('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(ReplayScreen), findsNothing);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(find.text('Greedy bot vs Gemma 4 E2B'), findsOneWidget);
  });

  testWidgets('an added model is named by its label', (tester) async {
    _size(tester, const Size(390, 844));
    final catalog = builtInCatalog();
    await catalog.add(_tiny);
    final (game, decisions) = await _played();
    await games.addFinished(
      SavedGame(seed: 2, players: ['human', _tiny.id], actions: game.actions),
    );
    writeLog([
      ...decisions,
      _game('2', ['You', _tiny.id], 1, scores: [35, 240]),
    ]);
    await open(tester, catalog: catalog);
    expect(find.text('You vs Tiny'), findsOneWidget);
    expect(find.text('Tiny won 240–35 · 5 hands'), findsOneWidget);
  });

  testWidgets('a game naming a model no longer in the catalog shows its id', (
    tester,
  ) async {
    _size(tester, const Size(390, 844));
    final (game, decisions) = await _played();
    await games.addFinished(
      SavedGame(seed: 2, players: ['human', _tiny.id], actions: game.actions),
    );
    writeLog([
      ...decisions,
      _game('2', ['You', _tiny.id], 1, scores: [35, 240]),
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
    _size(tester, const Size(390, 844));
    final move = {'hand_no': 1, 'turn': 1};
    writeLog([
      {..._decision('1', 1, 9000, valid: false, fallback: true), ...move},
      {..._decision('1', 1, 1000), ...move},
      _game('1', ['You', _qwen], 1),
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
    _size(tester, const Size(390, 844));
    writeLog([
      _decision('1', 1, 1000, mode: 'json_reason'),
      _game('1', ['You', _qwen], 1),
      _game('2', ['You', 'Greedy bot'], 1),
      _decision('3', 0, 2000, mode: 'json_reason'),
      _decision('3', 1, 3000, mode: 'json_reason'),
      _decision('3', 1, 3000, mode: 'json_action'),
      _game('3', [_qwen, _gemma], 0),
      _decision('4', 0, 4000, mode: 'score'),
      _game('4', [_gemma, 'Greedy bot'], 0),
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
      'Gemma 4 E2B: Mixed settings',
      'Gemma 4 E2B: 3.0 s/move',
      'Qwen3.5 0.8B: With reason · prompt v1',
      'Qwen3.5 0.8B: 2.0 s/move',
      'Gemma 4 E2B: Score · prompt v1',
      'Gemma 4 E2B: 4.0 s/move',
    ]);
  });

  testWidgets('results fit 360x640 at text scale 1.3', (tester) async {
    _size(tester, const Size(360, 640));
    await games.addFinished((await _played()).$1);
    writeLog([
      _decision('1', 0, 1000, mode: 'json_reason'),
      _decision('1', 1, 4000, valid: false, mode: 'json_action'),
      _game('1', [_qwen, _gemma], 0),
      _decision('2', 1, 1000, mode: 'json_reason'),
      _game('2', ['You', _qwen], 1),
    ]);
    await open(tester, textScale: 1.3);
    expect(tester.takeException(), isNull);
    expect(find.text('With reason · prompt v1'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Round robin'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Gemma 4 E2B: Action only · prompt v1'), findsOneWidget);
  });

  group('replay', () {
    Future<void> show(
      WidgetTester tester,
      SavedGame game,
      List<Map<String, Object?>> decisions, {
      Size size = const Size(390, 844),
      double textScale = 1,
    }) async {
      _size(tester, size);
      final log = await parseDecisionLog(
        Stream.fromIterable(decisions.map(jsonEncode)),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: ReplayScreen(
            game: game,
            decisions: log.whereType<LoggedDecision>().toList(),
            catalog: builtInCatalog(),
          ),
        ),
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

    testWidgets('replay steps forward and back', (tester) async {
      final (game, decisions) = await _played();
      final steps = replaySteps(2, game.actions)!;
      final total = game.actions.length;
      await show(tester, game, decisions);
      expect(find.text('Hand 1 · Move 0 of $total'), findsOneWidget);
      expectHands(steps[0].state);
      // Nothing before the deal.
      await step(tester, 'Step back');
      expect(find.text('Hand 1 · Move 0 of $total'), findsOneWidget);

      for (var i = 1; i <= 4; i++) {
        await step(tester, 'Step forward');
        expect(find.text('Hand 1 · Move $i of $total'), findsOneWidget);
        expectHands(steps[i].state);
        final turn = steps[i].before!.history.length;
        expect(
          find.textContaining('why 1/$turn'),
          steps[i].seat == 1 ? findsOneWidget : findsNothing,
        );
      }
      await step(tester, 'Step back');
      expect(find.text('Hand 1 · Move 3 of $total'), findsOneWidget);
      expectHands(steps[3].state);
    });

    testWidgets('replay says when a card is taken from the discard', (
      tester,
    ) async {
      final (game, decisions) = await _played();
      final steps = replaySteps(2, game.actions)!;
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

    testWidgets('replay runs through every hand to the end', (tester) async {
      final (game, decisions) = await _played();
      final steps = replaySteps(2, game.actions)!;
      await show(tester, game, decisions);
      for (var i = 1; i < steps.length; i++) {
        await step(tester, 'Step forward');
      }
      final last = steps.last.state;
      expect(
        find.text(
          'Hand ${last.handNo} · Move ${game.actions.length} '
          'of ${game.actions.length}',
        ),
        findsOneWidget,
      );
      await step(tester, 'Step forward');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the last move of a hand says who won it and the points', (
      tester,
    ) async {
      final (game, decisions) = await _played();
      final steps = replaySteps(2, game.actions)!;
      await show(tester, game, decisions);
      final winners = <int>{};
      for (var i = 1; i < steps.length; i++) {
        await step(tester, 'Step forward');
        final s = steps[i].state;
        if (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
          expect(find.textContaining('Hand to'), findsNothing);
          continue;
        }
        final result = s.lastHand!;
        winners.add(result.winner!);
        final name = ['You', 'Qwen3.5 0.8B'][result.winner!];
        expect(
          find.textContaining(' Hand to $name, ${result.points} points.'),
          findsOneWidget,
          reason: 'hand ${s.handNo}',
        );
      }
      expect(winners, {0, 1});
    });

    testWidgets('the last move of a drawn hand says so', (tester) async {
      // Nobody knocks, so the stock runs out.
      final ids = <String>[];
      var s = newGame(1);
      while (s.phase != Phase.handOver) {
        final action = legalActions(
          s,
        ).firstWhere((a) => a is PassUpcard || a is DrawStock || a is Discard);
        ids.add(action.id);
        s = apply(s, action);
      }
      expect(s.lastHand!.winner, isNull);
      await show(
        tester,
        SavedGame(seed: 1, players: ['human', _qwen], actions: ids),
        const [],
      );
      for (var i = 0; i < ids.length; i++) {
        expect(find.textContaining('The hand is a draw.'), findsNothing);
        await step(tester, 'Step forward');
      }
      expect(find.textContaining(' The hand is a draw.'), findsOneWidget);
    });

    testWidgets("a model's move may take two lines", (tester) async {
      final (game, decisions) = await _played();
      final steps = replaySteps(2, game.actions)!;
      await show(tester, game, decisions);
      for (var n = steps.indexWhere((s) => s.seat == 1); n > 0; n--) {
        await step(tester, 'Step forward');
      }
      final move = tester.widget<Text>(find.textContaining('Qwen3.5 0.8B: '));
      expect(move.maxLines, 2);
    });

    testWidgets('a model move without a logged reason says so', (tester) async {
      final (game, _) = await _played();
      final steps = replaySteps(2, game.actions)!;
      await show(tester, game, const []);
      final i = steps.indexWhere((s) => s.seat == 1);
      for (var n = 0; n < i; n++) {
        expect(find.text('No reason given'), findsNothing);
        await step(tester, 'Step forward');
      }
      expect(find.text('No reason given'), findsOneWidget);
    });

    testWidgets('a bot is named and asked for no reasons', (tester) async {
      final (game, _) = await _played();
      final steps = replaySteps(2, game.actions)!;
      await show(
        tester,
        SavedGame(
          seed: 2,
          players: ['human', 'careful'],
          actions: game.actions,
        ),
        const [],
      );
      for (var i = 1; i < steps.length; i++) {
        await step(tester, 'Step forward');
        expect(find.text('No reason given'), findsNothing);
        expect(
          find.textContaining('Careful bot: '),
          steps[i].seat == 1 ? findsOneWidget : findsNothing,
        );
      }
    });

    testWidgets('a game that no longer replays says so', (tester) async {
      await show(
        tester,
        SavedGame(
          seed: 5,
          players: ['human', 'greedy'],
          actions: const ['bogus'],
        ),
        const [],
      );
      expect(find.text('This game no longer replays'), findsOneWidget);
    });

    testWidgets('replay fits 360x640 at text scale 1.3', (tester) async {
      final (game, decisions) = await _played();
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
  });
}
