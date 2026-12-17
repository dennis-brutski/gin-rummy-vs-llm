import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/decision_log_file.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/game/human_player.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/fake_pacing.dart';

/// A bot that waits for [gate] (when set) before answering like Greedy.
class _GatedPlayer implements Player {
  final _greedy = GreedyPlayer();
  Completer<void>? gate;
  int calls = 0;

  @override
  String get name => 'gated';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    calls++;
    final g = gate;
    if (g != null) await g.future;
    return _greedy.decide(view, legal);
  }
}

SeatInfo _bot([Player? p]) => SeatInfo(
  name: 'Greedy bot',
  id: 'greedy',
  kind: 'bot',
  player: p ?? GreedyPlayer(),
);

SeatInfo _human() =>
    SeatInfo(name: 'You', kind: 'human', player: HumanPlayer());

/// Pumps fake time until [f] completes.
Future<void> _drive(WidgetTester tester, Future<void> f) async {
  var done = false;
  unawaited(f.whenComplete(() => done = true));
  for (var i = 0; i < 100000 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(done, isTrue, reason: 'future did not complete');
}

bool _over(GameState s) =>
    s.phase == Phase.handOver || s.phase == Phase.gameOver;

/// A game played by a simple rule (draw from stock, discard the highest
/// card) up to a position where [seat] may knock with more than one
/// grouping, the second with other deadwood than the first: its seed, the
/// ids played so far, and the knock with the second grouping.
({int seed, List<String> ids, Knock knock}) _choiceKnock({int seat = 0}) {
  for (var seed = 1; seed < 2000; seed++) {
    var s = newGame(seed);
    final ids = <String>[];
    while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
      final legal = legalActions(s);
      if (s.turn == seat) {
        for (final k in legal.whereType<Knock>()) {
          final rest = [
            for (final c in s.hands[seat])
              if (c != k.discard) c,
          ];
          final ways = [
            for (final w in meldChoices(rest))
              if (w.deadwoodPoints <= 10) w,
          ];
          if (ways.length > 1 &&
              ways[1].deadwoodPoints != ways[0].deadwoodPoints) {
            return (
              seed: seed,
              ids: ids,
              knock: Knock(k.discard, melds: ways[1].melds),
            );
          }
        }
      }
      final Action a;
      if (legal.contains(const PassUpcard())) {
        a = const PassUpcard();
      } else if (legal.contains(const DrawStock())) {
        a = const DrawStock();
      } else {
        final discards = legal.whereType<Discard>().toList()
          ..sort(
            (x, y) =>
                bestMelds([
                  for (final c in s.hands[s.turn])
                    if (c != x.card) c,
                ]).deadwoodPoints.compareTo(
                  bestMelds([
                    for (final c in s.hands[s.turn])
                      if (c != y.card) c,
                  ]).deadwoodPoints,
                ),
          );
        a = discards.first;
      }
      ids.add(a.id);
      s = apply(s, a);
    }
  }
  throw StateError('no position with a choice of knocks');
}

void main() {
  testWidgets('bot vs bot plays a hand to the end', (tester) async {
    final c = GameController(
      seats: [_bot(), _bot()],
      seed: 1,
      store: MemoryGameStore(),
    );
    await _drive(tester, c.start());
    expect(_over(c.state), isTrue);
    expect(c.lastHandResult, isNotNull);
    expect(
      c.steps.where((s) => s.decision != null),
      hasLength(c.state.history.length),
    );
    c.dispose();
  });

  testWidgets('bots wait between their moves so they can be watched', (
    tester,
  ) async {
    final c = GameController(
      seats: [_bot(), _bot()],
      seed: 1,
      store: MemoryGameStore(),
    );
    unawaited(c.start());
    await tester.pump();
    expect(c.state.history.length, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(c.state.history.length, 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(c.state.history.length, 2);
    c.setSpeed(4);
    // The wait already running keeps its length; the next is 150 ms.
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.state.history.length, 3);
    await tester.pump(const Duration(milliseconds: 150));
    expect(c.state.history.length, 4);
    c.pause();
    await _drive(tester, c.start());
    c.dispose();
  });

  testWidgets('human seat waits for act', (tester) async {
    final c = GameController(
      seats: [_human(), _bot()],
      seed: 1,
      store: MemoryGameStore(),
    );
    await _drive(tester, c.start());
    await tester.pump();
    expect(c.state.turn, 0);
    expect(c.humanLegal, isNotEmpty);
    expect(c.humanLegal, legalActions(c.state));
    final before = c.state.history.length;
    c.act(c.humanLegal.first);
    await tester.pump();
    expect(c.state.history.length, before + 1);
    expect(c.lastDecision[0]?.action, c.state.history.last.action);
    c.dispose();
  });

  testWidgets('a HumanPlayer reused after dispose mid-turn is asked again', (
    tester,
  ) async {
    final human = SeatInfo(name: 'You', kind: 'human', player: HumanPlayer());
    final first = GameController(
      seats: [human, _bot()],
      seed: 1,
      store: MemoryGameStore(),
    );
    await _drive(tester, first.start());
    expect(first.humanLegal, isNotEmpty);
    first.dispose();

    final second = GameController(
      seats: [human, _bot()],
      seed: 1,
      store: MemoryGameStore(),
    );
    await _drive(tester, second.start());
    expect(second.humanLegal, isNotEmpty);
    second.act(second.humanLegal.first);
    await tester.pump();
    expect(second.state.history.length, 1);
    second.dispose();
  });

  testWidgets('act ignores illegal or foreign actions', (tester) async {
    final gated = _GatedPlayer();
    final c = GameController(
      seats: [_human(), _bot(gated)],
      seed: 1,
      store: MemoryGameStore(),
    );
    await _drive(tester, c.start());
    final start = c.state;
    // Illegal: a discard while the upcard is offered.
    c.act(Discard(c.state.hands[0].first));
    await tester.pump();
    expect(identical(c.state, start), isTrue);

    // A double tap applies once, and nothing works on the bot's turn.
    gated.gate = Completer();
    c.act(const PassUpcard());
    c.act(const PassUpcard());
    await tester.pump();
    expect(c.state.history.length, 1);
    expect(c.state.turn, 1);
    expect(c.humanLegal, isEmpty);
    c.act(const PassUpcard());
    await tester.pump();
    expect(c.state.history.length, 1);
    gated.gate!.complete();
    await tester.pump();
    c.dispose();
  });

  testWidgets('act takes a knock with chosen melds and ignores bad melds', (
    tester,
  ) async {
    final found = _choiceKnock();
    final c = GameController(
      seats: [_human(), _bot()],
      seed: found.seed,
      store: MemoryGameStore(),
      replay: found.ids,
    );
    expect(c.restoreFailed, isFalse);
    await _drive(tester, c.start());
    await tester.pump();
    expect(c.humanLegal, isNotEmpty);
    final start = c.state;
    final bad = Knock(
      found.knock.discard,
      melds: [found.knock.melds!.first.take(2).toList()],
    );
    c.act(bad);
    await tester.pump();
    expect(identical(c.state, start), isTrue);

    c.act(found.knock);
    await tester.pump();
    expect(c.state.history.last.action.id, found.knock.id);
    expect(
      c.state.lastHand!.knockerMelds!.melds,
      unorderedEquals(found.knock.melds!),
    );
    c.dispose();
  });

  testWidgets('thinkingSeat is set while the bot decides', (tester) async {
    final gated = _GatedPlayer()..gate = Completer();
    final c = GameController(
      seats: [_bot(gated), _human()],
      seed: 1,
      store: MemoryGameStore(),
    );
    unawaited(c.start());
    await tester.pump();
    expect(c.thinkingSeat, 0);
    expect(c.humanLegal, isEmpty);
    await tester.pump(const Duration(milliseconds: 350));
    expect(c.thinkingFor, const Duration(milliseconds: 300));
    gated.gate!.complete();
    await tester.pump();
    expect(c.thinkingSeat, isNull);
    expect(c.state.history.length, 1);
    c.dispose();
  });

  testWidgets('pause stops after the current decision; step does exactly one', (
    tester,
  ) async {
    final gated = _GatedPlayer()..gate = Completer();
    final c = GameController(
      seats: [_bot(gated), _bot(gated)],
      seed: 1,
      store: MemoryGameStore(),
    );
    final run = c.start();
    await tester.pump();
    expect(c.thinkingSeat, 0);
    c.pause();
    expect(c.paused, isTrue);
    gated.gate!.complete();
    gated.gate = null;
    await _drive(tester, run);
    await tester.pump(const Duration(seconds: 5));
    expect(c.state.history.length, 1);

    await _drive(tester, c.step());
    expect(c.state.history.length, 2);
    await tester.pump(const Duration(seconds: 5));
    expect(c.state.history.length, 2);

    c.resume();
    expect(c.paused, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(c.state.history.length, greaterThan(2));
    c.pause();
    await tester.pump(const Duration(seconds: 1));
    c.dispose();
  });

  testWidgets('resume during a step plays on when the step ends', (
    tester,
  ) async {
    final first = Completer<void>();
    final second = Completer<void>();
    final gated = _GatedPlayer()..gate = first;
    final c = GameController(
      seats: [_bot(gated), _bot(gated)],
      seed: 1,
      store: MemoryGameStore(),
    );
    c.pause();
    unawaited(c.step());
    await tester.pump();
    expect(gated.calls, 1);

    c.resume();
    await tester.pump(const Duration(seconds: 5));
    expect(gated.calls, 1);
    expect(c.state.history, isEmpty);

    // The next move comes after the usual wait, again one decision at a time.
    gated.gate = second;
    first.complete();
    await tester.pump();
    expect(c.state.history.length, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(gated.calls, 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(gated.calls, 2);
    await tester.pump(const Duration(seconds: 5));
    expect(gated.calls, 2);
    expect(c.state.history.length, 1);

    gated.gate = null;
    second.complete();
    await tester.pump();
    expect(c.state.history.length, 2);
    await tester.pump(const Duration(milliseconds: 600));
    expect(c.state.history.length, 3);
    c.dispose();
  });

  testWidgets('decisions are reported and kept for the hand', (tester) async {
    final seen = <(int, String)>[];
    final c = GameController(
      seats: [_bot(), _bot()],
      seed: 1,
      store: MemoryGameStore(),
      onDecision: (before, seat, legal, d) {
        if (before.turn == seat && legal.contains(d.action)) {
          seen.add((seat, d.action.id));
        }
      },
    );
    await _drive(tester, c.start());
    expect(seen, [for (final h in c.state.history) (h.seat, h.action.id)]);
    expect(
      [for (final s in c.steps) ?s.decision?.action],
      [for (final h in c.state.history) h.action],
    );
    if (c.state.phase == Phase.handOver) {
      final run = c.nextHand();
      await tester.pump();
      expect(c.state.handNo, 2);
      final hand = c.steps.where((s) => s.before?.handNo == 2);
      expect(hand, hasLength(1));
      expect(hand.single.decision!.action, c.state.history.single.action);
      c.pause();
      await _drive(tester, run);
    }
    await tester.pump(const Duration(seconds: 1));
    c.dispose();
  });

  testWidgets('every action is saved', (tester) async {
    final store = MemoryGameStore();
    final c = GameController(seats: [_human(), _bot()], seed: 7, store: store);
    await _drive(tester, c.start());
    c.act(c.humanLegal.first);
    await tester.pump();
    final saved = (await store.load())!;
    expect(saved.seed, 7);
    expect(saved.players, ['human', 'greedy']);
    expect(saved.actions, [for (final h in c.state.history) h.action.id]);
    await tester.pump(const Duration(seconds: 2));
    c.dispose();
  });

  testWidgets('restore replays to the same state', (tester) async {
    final store = MemoryGameStore();
    late GameController c;
    var count = 0;
    c = GameController(
      seats: [_bot(), _bot()],
      seed: 3,
      store: store,
      onDecision: (_, _, _, _) {
        if (++count == 15) c.pause();
      },
    );
    await _drive(tester, c.start());
    await tester.pump();
    expect(c.state.history.length, 15);
    final saved = (await store.load())!;
    expect(saved.actions.length, 15);

    final restored = GameController(
      seats: [_bot(), _bot()],
      seed: saved.seed,
      store: store,
      replay: saved.actions,
    );
    expect(restored.restoreFailed, isFalse);
    expect(restored.state.hands, c.state.hands);
    expect(restored.state.discardPile, c.state.discardPile);
    expect(restored.state.stock, c.state.stock);
    expect(restored.state.turn, c.state.turn);
    expect(restored.state.phase, c.state.phase);
    c.dispose();
    restored.dispose();
  });

  testWidgets('unreplayable save is dropped', (tester) async {
    final store = MemoryGameStore();
    await store.save(
      SavedGame(
        seed: 5,
        players: ['human', 'greedy'],
        actions: ['pass', 'bogus'],
      ),
    );
    expect(replayActions(5, ['pass', 'bogus']), isNull);

    final c = GameController(
      seats: [_human(), _bot()],
      seed: 5,
      store: store,
      replay: const ['pass', 'bogus'],
    );
    await tester.pump();
    expect(c.restoreFailed, isTrue);
    expect(c.state.history, isEmpty);
    expect(c.state.hands, newGame(5).hands);
    expect(await store.load(), isNull);
    c.dispose();
  });

  testWidgets('finished game is stored', (tester) async {
    final store = MemoryGameStore();
    final c = GameController(seats: [_bot(), _bot()], seed: 2, store: store);
    await _drive(tester, c.start());
    while (c.state.phase != Phase.gameOver) {
      await _drive(tester, c.nextHand());
    }
    final finished = await store.finished();
    expect(finished, hasLength(1));
    expect(finished.single.seed, 2);
    expect(finished.single.players, ['greedy', 'greedy']);
    expect(replayActions(2, finished.single.actions)?.phase, Phase.gameOver);
    expect(await store.load(), isNull);
    c.dispose();
  });

  testWidgets('onGameEnd is called once with the record of the game', (
    tester,
  ) async {
    final records = <GameRecord>[];
    final c = GameController(
      seats: [_bot(), _bot()],
      seed: 2,
      store: MemoryGameStore(),
      onGameEnd: records.add,
    );
    final hands = <HandResult>[];
    await _drive(tester, c.start());
    hands.add(c.lastHandResult!);
    while (c.state.phase != Phase.gameOver) {
      expect(records, isEmpty);
      await _drive(tester, c.nextHand());
      hands.add(c.lastHandResult!);
    }
    final r = records.single;
    expect(r.seed, 2);
    expect(r.players, ['Greedy bot', 'Greedy bot']);
    expect(r.winner, c.state.lastHand!.winner);
    expect(r.finalScores, c.state.finalScores);
    expect(r.hands, c.state.handNo);
    expect(
      [for (final h in r.handResults) (h.winner, h.points)],
      [for (final h in hands) (h.winner, h.points)],
    );
    c.dispose();
  });

  testWidgets('a restored game reports every hand at its end', (tester) async {
    final store = MemoryGameStore();
    final c = GameController(seats: [_bot(), _bot()], seed: 2, store: store);
    await _drive(tester, c.start());
    while (c.state.phase != Phase.gameOver) {
      await _drive(tester, c.nextHand());
    }
    c.dispose();
    final ids = (await store.finished()).single.actions;
    final records = <GameRecord>[];
    final restored = GameController(
      seats: [_bot(), _bot()],
      seed: 2,
      store: MemoryGameStore(),
      replay: ids.sublist(0, ids.length - 1),
      onGameEnd: records.add,
    );
    await _drive(tester, restored.start());
    expect(restored.state.phase, Phase.gameOver);
    expect(records.single.handResults, hasLength(restored.state.handNo));
    restored.dispose();
  });

  testWidgets('every decision of the game is kept with its seat', (
    tester,
  ) async {
    final c = GameController(
      seats: [_bot(), _bot()],
      seed: 1,
      store: MemoryGameStore(),
    );
    await _drive(tester, c.start());
    final firstHand = [for (final h in c.state.history) (h.seat, h.action)];
    expect([
      for (final d in c.decisions) (d.seat, d.decision.action),
    ], firstHand);
    if (c.state.phase == Phase.handOver) {
      final run = c.nextHand();
      await tester.pump();
      expect(c.decisions, hasLength(firstHand.length + 1));
      c.pause();
      await _drive(tester, run);
    }
    await tester.pump(const Duration(seconds: 1));
    c.dispose();
  });

  testWidgets('steps are those of the saved actions, with the decisions', (
    tester,
  ) async {
    final store = MemoryGameStore();
    final decided = <Decision>[];
    final c = GameController(
      seats: [_bot(), _bot()],
      seed: 2,
      store: store,
      onDecision: (_, _, _, d) => decided.add(d),
    );
    await _drive(tester, c.start());
    expect(c.state.phase, Phase.handOver);
    final run = c.nextHand();
    await tester.pump();
    c.pause();
    await _drive(tester, run);

    final saved = (await store.load())!;
    final expected = replaySteps(2, saved.actions)!;
    expect(expected.last.state.handNo, 2);
    expect(expected.last.state.history, hasLength(1));
    expect(c.steps, hasLength(expected.length));
    for (final (i, step) in c.steps.indexed) {
      final want = expected[i];
      expect(step.action, want.action);
      expect(step.seat, want.seat);
      expect(step.before?.history, want.before?.history);
      expect(step.state.handNo, want.state.handNo);
      expect(step.state.phase, want.state.phase);
      expect(step.state.hands, want.state.hands);
      expect(step.state.stock, want.state.stock);
      expect(step.state.discardPile, want.state.discardPile);
      expect(step.state.history, want.state.history);
      expect(step.decision == null, step.action == null);
    }
    expect([for (final s in c.steps) ?s.decision], decided);
    expect(c.steps.clear, throwsUnsupportedError);
    c.dispose();
  });

  testWidgets('known reasons are on the steps but not among the decisions', (
    tester,
  ) async {
    final c = GameController(
      seats: [_bot(), _bot()],
      seed: 7,
      store: MemoryGameStore(),
      replay: const ['pass', 'pass', 'draw stock'],
      reasons: const {(1, 1): 'too high'},
    );
    expect(
      [for (final s in c.steps) s.decision?.reason],
      [null, null, 'too high', null],
    );
    expect(c.decisions, isEmpty);
    expect(c.lastDecision, isEmpty);

    c.pause();
    await c.step();
    expect(c.decisions, hasLength(1));
    expect(c.lastDecision.keys, [c.steps.last.seat]);
    c.dispose();
  });

  group('pacing', () {
    test('bots wait 600 ms divided by the speed between their moves', () async {
      final pacing = SteppedPacing();
      final c = GameController(
        seats: [_bot(), _bot()],
        seed: 1,
        store: MemoryGameStore(),
        pacing: pacing,
      );
      unawaited(c.start());
      await pumpEventQueue();
      expect(c.state.history, hasLength(1));
      expect(pacing.waits, [const Duration(milliseconds: 600)]);

      c.setSpeed(2);
      pacing.next();
      await pumpEventQueue();
      expect(c.state.history, hasLength(2));
      expect(pacing.waits, [const Duration(milliseconds: 300)]);

      c.setSpeed(4);
      pacing.next();
      await pumpEventQueue();
      expect(c.state.history, hasLength(3));
      expect(pacing.waits, [const Duration(milliseconds: 150)]);
      c.dispose();
      expect(pacing.waits, isEmpty);
    });

    test('thinking time counts the pacing\'s 100 ms ticks', () async {
      final pacing = SteppedPacing();
      final gated = _GatedPlayer()..gate = Completer();
      final c = GameController(
        seats: [_bot(gated), _human()],
        seed: 1,
        store: MemoryGameStore(),
        pacing: pacing,
      );
      unawaited(c.start());
      await pumpEventQueue();
      expect(c.thinkingSeat, 0);
      expect(pacing.periods, [const Duration(milliseconds: 100)]);
      for (var i = 0; i < 3; i++) {
        pacing.tick();
      }
      expect(c.thinkingFor, const Duration(milliseconds: 300));
      gated.gate!.complete();
      await pumpEventQueue();
      expect(c.thinkingSeat, isNull);
      expect(pacing.periods, isEmpty);
      c.dispose();
    });

    test('instant pacing plays a bot hand to the end at once', () async {
      final c = GameController(
        seats: [_bot(), _bot()],
        seed: 1,
        store: MemoryGameStore(),
        pacing: const InstantPacing(),
      );
      await c.start();
      expect(_over(c.state), isTrue);
      c.dispose();
    });

    test('dispose ends a wait in progress', () async {
      final pacing = SteppedPacing();
      final c = GameController(
        seats: [_bot(), _bot()],
        seed: 1,
        store: MemoryGameStore(),
        pacing: pacing,
      );
      var done = false;
      unawaited(c.start().whenComplete(() => done = true));
      await pumpEventQueue();
      expect(pacing.waits, hasLength(1));
      c.dispose();
      await pumpEventQueue();
      expect(done, isTrue);
      expect(c.state.history, hasLength(1));
    });
  });

  test('a match store keeps finished games but no game in progress', () async {
    final inner = MemoryGameStore();
    final saved = SavedGame(seed: 1, players: ['human', 'greedy'], actions: []);
    await inner.save(saved);
    final store = FinishedOnlyGameStore(inner);
    await store.save(SavedGame(seed: 2, players: ['a', 'b'], actions: []));
    await store.clear();
    expect(await store.load(), isNull);
    expect((await inner.load())!.seed, 1);
    await store.addFinished(
      SavedGame(seed: 3, players: ['a', 'b'], actions: []),
    );
    expect([for (final g in await inner.finished()) g.seed], [3]);
    expect([for (final g in await store.finished()) g.seed], [3]);
  });

  group('replaySteps', () {
    test('has the deal of each hand and one step per action', () async {
      final ids = <String>[];
      final record = await playGame(
        [GreedyPlayer(), GreedyPlayer()],
        2,
        onDecision: (_, _, _, d) => ids.add(d.action.id),
      );
      final steps = replaySteps(2, ids)!;
      expect(steps, hasLength(ids.length + record.hands));
      expect(steps.first.action, isNull);
      expect(steps.first.state.hands, newGame(2).hands);
      expect([for (final s in steps) ?s.action?.id], ids);
      expect(steps.where((s) => s.action == null), hasLength(record.hands));
      expect(steps.last.state.phase, Phase.gameOver);
      // A step knows the position its move was made in.
      final second = steps[2];
      expect(second.before!.history, hasLength(1));
      expect(second.seat, steps[1].state.turn);
    });

    test('puts known reasons on their steps, by hand number and turn', () {
      final ids = ['pass', 'pass', 'draw stock'];
      final steps = replaySteps(
        7,
        ids,
        reasons: {(1, 0): 'no use', (1, 2): null, (2, 1): 'another hand'},
      )!;
      expect(
        [for (final s in steps) s.decision?.action.id],
        [null, 'pass', null, 'draw stock'],
      );
      expect(steps[1].decision!.reason, 'no use');
      expect(steps[3].decision!.reason, isNull);
    });

    test('replays a knock with chosen melds to the same score', () {
      final found = _choiceKnock();
      final ids = [...found.ids, found.knock.id];
      final steps = replaySteps(found.seed, ids)!;
      final last = steps.last;
      final hand = last.state.lastHand!;
      final expected = scoreHand(
        knocker: last.before!.turn,
        knockerHand: last.state.hands[last.before!.turn],
        defenderHand: last.state.hands[1 - last.before!.turn],
        kind: EndKind.knock,
        knockerMelds: found.knock.melds,
      );
      expect(hand.knockerMelds!.melds, unorderedEquals(found.knock.melds!));
      expect(
        hand.knockerMelds!.deadwoodPoints,
        isNot(bestMelds(last.state.hands[last.before!.turn]).deadwoodPoints),
      );
      expect((hand.winner, hand.points), (expected.winner, expected.points));
      expect(last.action!.id, found.knock.id);
    });

    test('is null when a knock names melds that are not valid', () {
      final found = _choiceKnock();
      final id = 'knock, discarding ${found.knock.discard}, melding 2♥ 3♥';
      expect(replaySteps(found.seed, [...found.ids, id]), isNull);
    });

    test('is null when an id is not legal', () {
      expect(replaySteps(5, ['pass', 'bogus']), isNull);
    });
  });

  group('replayActions', () {
    test('replays across hands', () {
      var s = newGame(4);
      final ids = <String>[];
      while (s.handNo < 3 || s.history.isEmpty) {
        if (s.phase == Phase.handOver) {
          s = nextHand(s);
          continue;
        }
        if (s.phase == Phase.gameOver) break;
        final legal = legalActions(s);
        final a = legal.contains(const DrawStock())
            ? const DrawStock()
            : legal.first;
        ids.add(a.id);
        s = apply(s, a);
      }
      final r = replayActions(4, ids)!;
      expect(r.handNo, s.handNo);
      expect(r.hands, s.hands);
      expect(r.history.length, s.history.length);
    });

    test('empty list is a new game', () {
      expect(replayActions(9, const [])!.hands, newGame(9).hands);
    });
  });

  group('readReasons', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('log'));
    tearDown(() async => dir.delete(recursive: true));

    test('has only the reasons of its game', () async {
      for (final id in ['5', '55']) {
        decisionLogFile(dir, gameId: id).onDecision(
          newGame(5),
          newGame(5).turn,
          const [PassUpcard()],
          Decision(
            const PassUpcard(),
            reason: 'game $id',
            meta: const {'model': 'm'},
          ),
        );
      }
      expect(await readReasons(dir, gameId: '5'), {(1, 0): 'game 5'});
      expect(await readReasons(dir, gameId: '1'), isEmpty);
    });

    test('is empty without a log', () async {
      expect(await readReasons(dir, gameId: '5'), isEmpty);
    });
  });

  group('SavedGame', () {
    test('round-trips through JSON', () {
      final g = SavedGame(
        seed: 3,
        players: ['human', 'qwen'],
        actions: ['pass', 'draw stock'],
      );
      final back = SavedGame.fromJson(g.toJson());
      expect(back.seed, 3);
      expect(back.players, ['human', 'qwen']);
      expect(back.actions, ['pass', 'draw stock']);
    });
  });

  group('FileGameStore', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('store'));
    tearDown(() async => dir.delete(recursive: true));

    test('saves, loads and clears the current game', () async {
      final store = FileGameStore(dir);
      expect(await store.load(), isNull);
      await store.save(
        SavedGame(seed: 1, players: ['human', 'greedy'], actions: ['pass']),
      );
      expect(File('${dir.path}/current_game.json').existsSync(), isTrue);
      final loaded = (await FileGameStore(dir).load())!;
      expect(loaded.seed, 1);
      expect(loaded.actions, ['pass']);
      await store.clear();
      expect(await store.load(), isNull);
      await store.clear();
    });

    test('a corrupt current game loads as none', () async {
      File('${dir.path}/current_game.json').writeAsStringSync('{nope');
      expect(await FileGameStore(dir).load(), isNull);
    });

    test('appends finished games', () async {
      final store = FileGameStore(dir);
      expect(await store.finished(), isEmpty);
      await store.addFinished(
        SavedGame(seed: 1, players: ['human', 'greedy'], actions: ['pass']),
      );
      await store.addFinished(
        SavedGame(seed: 2, players: ['greedy', 'greedy'], actions: []),
      );
      expect(
        File('${dir.path}/finished_games.jsonl').readAsLinesSync(),
        hasLength(2),
      );
      final all = await FileGameStore(dir).finished();
      expect([for (final g in all) g.seed], [1, 2]);
    });
  });
}
