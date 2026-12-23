import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/fake_pacing.dart';
import 'support/memory_added_models_file.dart';
import 'support/phone_view.dart';
import 'support/positions.dart';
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

GameController _restored(Position at) => _game([
  SeatInfo(name: 'You', kind: 'human', player: GreedyPlayer()),
  SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
], at: at);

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
      catalog: builtInCatalog(),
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
    final defender = c.seats[1 - r.knocker!].name;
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
      SeatInfo(name: 'You', kind: 'human', player: GreedyPlayer()),
      SeatInfo(name: 'Gemma 4 E2B', kind: 'llm', player: _Explaining()),
    ]);
    await c.start();
    expect(c.lastHandResult, isNotNull);
    await _show(tester, c);

    expect(find.text('How Gemma 4 E2B played the hand'), findsOneWidget);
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
      SeatInfo(name: 'qwen3.5-0.8b', kind: 'llm', player: _Saying('Qwen')),
      SeatInfo(name: 'gemma-4-e2b', kind: 'llm', player: _Saying('Gemma')),
    ]);
    await c.start();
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
  });

  testWidgets('a model in seat 1 against a bot lists its moves', (
    tester,
  ) async {
    final c = _game([
      SeatInfo(name: 'qwen3.5-0.8b', kind: 'llm', player: _Saying('Qwen')),
      SeatInfo(name: 'Greedy bot', kind: 'bot', player: GreedyPlayer()),
    ]);
    await c.start();
    expect(c.lastHandResult, isNotNull);
    await _show(tester, c);

    expect(find.text('How Qwen3.5 0.8B played the hand'), findsOneWidget);
    expect(find.text('How Greedy bot played the hand'), findsNothing);
    expect(find.textContaining('“Qwen 1”'), findsOneWidget);
  });

  testWidgets('game over with no human seat: the winner wins', (tester) async {
    final c = _game([
      SeatInfo(name: 'qwen3.5-0.8b', kind: 'llm', player: GreedyPlayer()),
      SeatInfo(name: 'gemma-4-e2b', kind: 'llm', player: GreedyPlayer()),
    ], at: greedyGame);
    expect(c.state.phase, Phase.gameOver);
    final w = c.lastHandResult!.winner!;
    final f = c.state.finalScores!;
    await _show(tester, c);
    final who = w == 0 ? 'Qwen3.5 0.8B wins' : 'Gemma 4 E2B wins';
    expect(find.text('Game over: $who ${f[w]}–${f[1 - w]}'), findsOneWidget);
  });

  testWidgets('game over shows winner and Home', (tester) async {
    final c = _restored(greedyGame);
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
  });
}
