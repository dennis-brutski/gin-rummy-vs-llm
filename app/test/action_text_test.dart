import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/models/participant.dart';
import 'package:gin_app/src/ui/action_text.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/memory_added_models_file.dart';
import 'support/positions.dart';

bool _pass(Action a) => a is PassUpcard;
bool _stock(Action a) => a is DrawStock;
bool _discard(Action a) => a is Discard;

void main() {
  group('describeStep', () {
    final catalog = builtInCatalog();
    const you = 'You';
    const terse = 'Terse 0.8B';
    List<Participant> players(List<String> ids) => [
      for (final id in ids) Participant.fromId(id, catalog),
    ];
    final model = players(['human', 'terse-0.8b']);
    final steps = replaySteps(greedyGame.seed, greedyGame.actions)!;

    test('a deal names its hand, for every hand of the game', () {
      final deals = steps.where((s) => s.action == null);
      expect(
        [for (final s in deals) describeStep(s, model)],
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
            describeStep(s, model).move,
            startsWith('${[you, terse][s.seat!]}: ${describeAction(action)}'),
          );
        }
      }
    });

    test('a move says the draw that began its turn first', () {
      final s = steps.firstWhere((s) => s.action is Discard);
      final discard = describeAction(s.action!);
      expect(
        describeStep(s, model, drew: const DrawStock()).move,
        startsWith('${[you, terse][s.seat!]}: Drew from the stock. $discard'),
      );
    });

    test('the last move of a hand says who won it and the points', () {
      final winners = <int>{};
      for (final s in steps) {
        final move = describeStep(s, model).move;
        final phase = s.state.phase;
        if (phase != Phase.handOver && phase != Phase.gameOver) {
          expect(move, isNot(contains('Hand to')));
          continue;
        }
        final result = s.state.lastHand!;
        winners.add(result.winner!);
        final name = [you, terse][result.winner!];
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
        for (final s in replaySteps(1, ids)!) describeStep(s, model).move,
      ];
      expect(moves.last, endsWith(' The hand is a draw.'));
      expect(
        moves.take(moves.length - 1),
        everyElement(isNot(contains('The hand is a draw.'))),
      );
    });

    test('a bot is named and asked for no reasons', () {
      for (final s in steps) {
        final (:move, :reason) = describeStep(s, players(['human', 'neural-search']));
        expect(reason, isNull);
        expect(move.startsWith('Thinking Neural bot: '), s.seat == 1);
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
          describeStep(s, model).reason,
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
