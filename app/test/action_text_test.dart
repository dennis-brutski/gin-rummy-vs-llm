import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/action_text.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/memory_added_models_file.dart';
import 'support/positions.dart';

/// The steps of a game on [seed] in which each move is the first legal one
/// that the next of [wanted] accepts.
List<ReplayStep> _steps(int seed, List<bool Function(Action a)> wanted) {
  final ids = <String>[];
  for (final want in wanted) {
    var s = replayActions(seed, ids)!;
    if (s.phase == Phase.handOver) s = nextHand(s);
    ids.add(legalActions(s).firstWhere(want).id);
  }
  return replaySteps(seed, ids)!;
}

bool _pass(Action a) => a is PassUpcard;
bool _takeUpcard(Action a) => a is TakeUpcard;
bool _stock(Action a) => a is DrawStock;
bool _takeDiscard(Action a) => a is TakeDiscard;
bool _discard(Action a) => a is Discard;

void main() {
  group('drawBeforeLastMove', () {
    test('a draw from the stock', () {
      final steps = _steps(1, [_pass, _pass, _stock, _discard]);
      expect(drawBeforeLastMove(steps, steps.last.seat!), const DrawStock());
    });

    test('a card taken from the discard', () {
      final steps = _steps(1, [
        ...[_pass, _pass, _stock, _discard],
        ...[_takeDiscard, _discard],
      ]);
      final card = (steps[4].action! as Discard).card;
      final seat = steps.last.seat!;
      expect(drawBeforeLastMove(steps, seat), TakeDiscard(card));
      // The other seat's last turn is still known.
      expect(drawBeforeLastMove(steps, 1 - seat), const DrawStock());
    });

    test('the upcard taken', () {
      final steps = _steps(1, [_takeUpcard, _discard]);
      final card = steps.first.state.discardPile.single;
      expect(drawBeforeLastMove(steps, steps.last.seat!), TakeUpcard(card));
    });

    test('a pass has no draw', () {
      final steps = _steps(1, [_pass]);
      final seat = steps.last.seat!;
      expect(drawBeforeLastMove(steps, seat), isNull);
      // The other seat has not moved at all.
      expect(drawBeforeLastMove(steps, 1 - seat), isNull);
    });

    test('a draw alone is no finished turn', () {
      final steps = _steps(1, [_pass, _pass, _stock]);
      expect(drawBeforeLastMove(steps, steps.last.seat!), isNull);
    });

    test('the first move of a new hand does not look past its deal', () {
      // Nobody knocks, so the stock runs out; then the first move of hand 2.
      final ids = <String>[];
      var s = newGame(1);
      while (s.phase != Phase.handOver) {
        final a = legalActions(s)
            .firstWhere((a) => _pass(a) || _stock(a) || _discard(a));
        ids.add(a.id);
        s = apply(s, a);
      }
      final ended = replaySteps(1, ids)!;
      for (final seat in [0, 1]) {
        expect(drawBeforeLastMove(ended, seat), const DrawStock());
      }

      final steps = replaySteps(1, [...ids, 'pass'])!;
      final seat = steps.last.seat!;
      expect(steps.last.before!.handNo, 2);
      expect(drawBeforeLastMove(steps, seat), isNull);
      // The other seat last moved in hand 1.
      expect(drawBeforeLastMove(steps, 1 - seat), const DrawStock());
    });
  });

  group('describeStep', () {
    final catalog = builtInCatalog();
    const you = 'You';
    const qwen = 'Qwen3.5 0.8B';
    const model = ['human', 'qwen3.5-0.8b'];
    final steps = replaySteps(greedyGame.seed, greedyGame.actions)!;

    test('a deal names its hand, for every hand of the game', () {
      final deals = steps.where((s) => s.action == null);
      expect(
        [for (final s in deals) describeStep(s, model, catalog)],
        [
          for (var hand = 1; hand <= steps.last.state.handNo; hand++)
            (move: 'Hand $hand is dealt.', reason: null),
        ],
      );
    });

    test('a move names its player and the action', () {
      for (final s in steps) {
        if (s.action case final action?) {
          expect(
            describeStep(s, model, catalog).move,
            startsWith('${[you, qwen][s.seat!]}: ${describeAction(action)}'),
          );
        }
      }
    });

    test('a move says the draw that began its turn first', () {
      final s = steps.firstWhere((s) => s.action is Discard);
      final discard = describeAction(s.action!);
      expect(
        describeStep(s, model, catalog, drew: const DrawStock()).move,
        startsWith('${[you, qwen][s.seat!]}: Drew from the stock. $discard'),
      );
    });

    test('the last move of a hand says who won it and the points', () {
      final winners = <int>{};
      for (final s in steps) {
        final move = describeStep(s, model, catalog).move;
        final phase = s.state.phase;
        if (phase != Phase.handOver && phase != Phase.gameOver) {
          expect(move, isNot(contains('Hand to')));
          continue;
        }
        final result = s.state.lastHand!;
        winners.add(result.winner!);
        final name = [you, qwen][result.winner!];
        expect(
          move,
          endsWith(' Hand to $name, ${result.points} points.'),
          reason: 'hand ${s.state.handNo}',
        );
      }
      expect(winners, {0, 1});
    });

    test('the last move of a drawn hand says so', () {
      // Nobody knocks, so the stock runs out.
      var s = newGame(1);
      final ids = <String>[];
      while (s.phase != Phase.handOver) {
        final a = legalActions(s)
            .firstWhere((a) => _pass(a) || _stock(a) || _discard(a));
        ids.add(a.id);
        s = apply(s, a);
      }
      expect(s.lastHand!.winner, isNull);
      final moves = [
        for (final s in replaySteps(1, ids)!)
          describeStep(s, model, catalog).move,
      ];
      expect(moves.last, endsWith(' The hand is a draw.'));
      expect(
        moves.take(moves.length - 1),
        everyElement(isNot(contains('The hand is a draw.'))),
      );
    });

    test('a bot is named and asked for no reasons', () {
      for (final s in steps) {
        final (:move, :reason) = describeStep(s, const [
          'human',
          'careful',
        ], catalog);
        expect(reason, isNull);
        expect(move.startsWith('Careful bot: '), s.seat == 1);
      }
    });

    test("only a model's move has a reason, and none when it gave none", () {
      final at = steps.indexWhere((s) => s.seat == 1);
      final turn = steps[at].before!.history.length;
      final reasoned = replaySteps(
        greedyGame.seed,
        greedyGame.actions,
        reasons: {(1, turn): 'It fits'},
      )!;
      for (final (i, s) in reasoned.indexed) {
        expect(
          describeStep(s, model, catalog).reason,
          s.seat != 1
              ? isNull
              : i == at
              ? '“It fits”'
              : isNull,
        );
      }
    });
  });
}
