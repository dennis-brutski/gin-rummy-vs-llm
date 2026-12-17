import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/memory_added_models_file.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

/// Greedy that explains itself, standing in for an LLM.
class _Explaining implements Player {
  final _greedy = GreedyPlayer();
  var _n = 0;

  @override
  String get name => 'Gemma 4 E2B';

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

/// Greedy self-play from [newGame] until a hand ends as [want] says (or the
/// game ends, when [gameOver]); returns the seed and every action id.
Future<(int, List<String>)> _play({
  bool Function(HandResult r)? want,
  bool gameOver = false,
}) async {
  final bots = [GreedyPlayer(), GreedyPlayer()];
  for (var seed = 1; seed < 2000; seed++) {
    var s = newGame(seed);
    final ids = <String>[];
    while (true) {
      if (s.phase == Phase.gameOver) {
        if (gameOver) return (seed, ids);
        break;
      }
      if (s.phase == Phase.handOver) {
        if (!gameOver && want!(s.lastHand!)) return (seed, ids);
        s = nextHand(s);
        continue;
      }
      final legal = legalActions(s);
      final d = await bots[s.turn].decide(viewFor(s, s.turn), legal);
      ids.add(d.action.id);
      s = apply(s, d.action);
    }
  }
  throw StateError('no such game found');
}

GameController _restored(int seed, List<String> ids) => GameController(
  seats: [
    SeatInfo(name: 'You', kind: 'human', player: GreedyPlayer()),
    SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
  ],
  seed: seed,
  store: MemoryGameStore(),
  replay: ids,
);

Future<void> _show(
  WidgetTester tester,
  GameController c, {
  VoidCallback? onNext,
  VoidCallback? onHome,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: HandResultScreen(
        controller: c,
        catalog: builtInCatalog(),
        onNext: onNext ?? () {},
        onHome: onHome ?? () {},
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('knock result shows points and both hands', (tester) async {
    final (seed, ids) = await _play(
      want: (r) => r.kind == EndKind.knock && !r.undercut,
    );
    final c = _restored(seed, ids);
    final r = c.lastHandResult!;
    var next = 0;
    await _show(tester, c, onNext: () => next++);

    expect(find.text('Knock +${r.points}'), findsOneWidget);
    final scorer = c.seats[r.winner!].name;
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
        'Score, You ${c.state.scores[0]}, Greedy bot ${c.state.scores[1]}',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Game over'), findsNothing);
    await tester.tap(find.text('Next hand'));
    expect(next, 1);
    c.dispose();
  });

  testWidgets('undercut headline', (tester) async {
    final (seed, ids) = await _play(
      want: (r) => r.kind == EndKind.knock && r.undercut,
    );
    final c = _restored(seed, ids);
    final r = c.lastHandResult!;
    await _show(tester, c);
    expect(find.text('Undercut! +${r.points}'), findsOneWidget);
    expect(find.textContaining('Knock +'), findsNothing);
    final defender = c.seats[1 - r.knocker!].name;
    expect(find.textContaining('$defender score'), findsOneWidget);
    c.dispose();
  });

  testWidgets('an undercut is explained by its bonus and the difference', (
    tester,
  ) async {
    final (seed, ids) = await _play(
      // Not a tie, so that there is a difference to show.
      want: (r) => r.undercut && r.points > 25,
    );
    final c = _restored(seed, ids);
    final r = c.lastHandResult!;
    await _show(tester, c);
    final difference =
        r.knockerMelds!.deadwoodPoints - r.defenderMelds!.deadwoodPoints;
    expect(
      find.textContaining('Undercut: 25 bonus + $difference difference.'),
      findsOneWidget,
    );
    c.dispose();
  });

  testWidgets('gin is explained by its bonus and the deadwood', (tester) async {
    final (seed, ids) = await _play(want: (r) => r.kind == EndKind.gin);
    final c = _restored(seed, ids);
    final deadwood = c.lastHandResult!.defenderMelds!.deadwoodPoints;
    await _show(tester, c);
    expect(
      find.textContaining('Gin: 25 bonus + $deadwood deadwood.'),
      findsOneWidget,
    );
    c.dispose();
  });

  testWidgets('AI reasons listed after the hand', (tester) async {
    final c = GameController(
      seats: [
        SeatInfo(name: 'You', kind: 'human', player: GreedyPlayer()),
        SeatInfo(name: 'Gemma 4 E2B', kind: 'llm', player: _Explaining()),
      ],
      seed: 3,
      store: MemoryGameStore(),
    );
    unawaited(c.start());
    for (var i = 0; i < 400 && c.lastHandResult == null; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(c.lastHandResult, isNotNull);
    await _show(tester, c);

    expect(find.text('How Gemma 4 E2B played the hand'), findsOneWidget);
    final aiMoves = c.state.history.where((h) => h.seat == 1).length;
    expect(aiMoves, greaterThan(0));
    for (var n = 1; n <= aiMoves; n++) {
      expect(find.textContaining('“Reason number $n”'), findsOneWidget);
    }
    expect(find.textContaining('Reason number ${aiMoves + 1}'), findsNothing);
    c.dispose();
    await tester.pump(const Duration(seconds: 1));

    // The bot gives no reasons: no section.
    final (seed, ids) = await _play(want: (r) => r.kind == EndKind.knock);
    final b = _restored(seed, ids);
    await _show(tester, b);
    expect(find.textContaining('played the hand'), findsNothing);
    b.dispose();
  });

  testWidgets('with no human seat, each model lists its own moves', (
    tester,
  ) async {
    final c = GameController(
      seats: [
        SeatInfo(name: 'qwen3.5-0.8b', kind: 'llm', player: _Saying('Qwen')),
        SeatInfo(name: 'gemma-4-e2b', kind: 'llm', player: _Saying('Gemma')),
      ],
      seed: 3,
      store: MemoryGameStore(),
    );
    unawaited(c.start());
    for (var i = 0; i < 400 && c.lastHandResult == null; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(c.lastHandResult, isNotNull);
    await _show(tester, c);

    expect(find.text('How Qwen3.5 0.8B played the hand'), findsOneWidget);
    expect(find.text('How Gemma 4 E2B played the hand'), findsOneWidget);
    for (final (seat, who) in [(0, 'Qwen'), (1, 'Gemma')]) {
      final moves = c.state.history.where((h) => h.seat == seat).length;
      expect(moves, greaterThan(0));
      for (var n = 1; n <= moves; n++) {
        expect(find.textContaining('“$who $n”'), findsOneWidget);
      }
    }
    c.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a model in seat 1 against a bot lists its moves', (
    tester,
  ) async {
    final c = GameController(
      seats: [
        SeatInfo(name: 'qwen3.5-0.8b', kind: 'llm', player: _Saying('Qwen')),
        SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
      ],
      seed: 3,
      store: MemoryGameStore(),
    );
    unawaited(c.start());
    for (var i = 0; i < 400 && c.lastHandResult == null; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(c.lastHandResult, isNotNull);
    await _show(tester, c);

    expect(find.text('How Qwen3.5 0.8B played the hand'), findsOneWidget);
    expect(find.text('How Greedy bot played the hand'), findsNothing);
    expect(find.textContaining('“Qwen 1”'), findsOneWidget);
    c.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('game over with no human seat: the winner wins', (tester) async {
    final (seed, ids) = await _play(gameOver: true);
    final c = GameController(
      seats: [
        SeatInfo(name: 'qwen3.5-0.8b', kind: 'llm', player: GreedyPlayer()),
        SeatInfo(name: 'gemma-4-e2b', kind: 'llm', player: GreedyPlayer()),
      ],
      seed: seed,
      store: MemoryGameStore(),
      replay: ids,
    );
    expect(c.state.phase, Phase.gameOver);
    final w = c.lastHandResult!.winner!;
    final f = c.state.finalScores!;
    await _show(tester, c);
    final who = w == 0 ? 'Qwen3.5 0.8B wins' : 'Gemma 4 E2B wins';
    expect(find.text('Game over: $who ${f[w]}–${f[1 - w]}'), findsOneWidget);
    c.dispose();
  });

  testWidgets('game over shows winner and Home', (tester) async {
    final (seed, ids) = await _play(gameOver: true);
    final c = _restored(seed, ids);
    expect(c.state.phase, Phase.gameOver);
    final w = c.lastHandResult!.winner!;
    final f = c.state.finalScores!;
    var home = 0;
    await _show(tester, c, onHome: () => home++);
    final who = w == 0 ? 'You win' : 'Greedy bot wins';
    expect(find.text('Game over: $who ${f[w]}–${f[1 - w]}'), findsOneWidget);
    expect(find.text('Next hand'), findsNothing);
    await tester.tap(find.text('Home'));
    expect(home, 1);
    c.dispose();
  });
}
