import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/action_text.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/models/participant.dart';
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

  group('describeLastTurn', () {
    List<ReplayStep> steps(String actions) =>
        replaySteps(greedyGame.seed, actions.split('; '))!;

    test('says where the card came from, then the discard', () {
      expect(
        describeLastTurn(steps('take upcard 4♥; discard K♣'), 0, 'Bot'),
        'Bot took 4♥ from the discard and discarded K♣. ',
      );
      expect(
        describeLastTurn(greedyGame.take(4).steps, 1, 'Bot'),
        'Bot drew from the stock and discarded J♦. ',
      );
    });

    test('says a pass', () {
      expect(describeLastTurn(steps('pass'), 0, 'Bot'), 'Bot passed. ');
    });

    test('is empty unless the seat has just ended its turn', () {
      expect(describeLastTurn(greedyGame.take(0).steps, 0, 'Bot'), '');
      expect(describeLastTurn(greedyGame.take(1).steps, 0, 'Bot'), '');
      expect(describeLastTurn(greedyGame.take(2).steps, 1, 'Bot'), '');
      expect(describeLastTurn(greedyGame.take(3).steps, 0, 'Bot'), '');
    });
  });

  group('a card drawn from the stock is never named', () {
    final players = [
      for (final id in ['human', 'terse-0.8b'])
        Participant.fromId(id, builtInCatalog()),
    ];

    /// Every text about the last of [steps].
    List<String> texts(List<ReplayStep> steps) {
      final step = steps.last;
      final seat = step.seat!;
      final turn = currentHand(steps).turns.last.steps;
      return [
        describeAction(step.action!),
        describeStep(step, players).move,
        describeStep(
          step,
          players,
          drew: drawBeforeLastMove(steps, seat),
        ).move,
        describeTurn([
          for (final s in turn) s.action!,
        ], upcard: turn.first.before!.discardPile.lastOrNull).join(),
        describeLastTurn(steps, seat, 'Bot'),
      ];
    }

    /// Checks the last of [steps]: its texts name only cards that have lain
    /// on the discard pile, so none that is still in a hand from the stock.
    void check(List<ReplayStep> steps) {
      final open = {
        for (final s in currentHand(steps).steps) ...s.state.discardPile,
      };
      for (final text in texts(steps)) {
        final named = [
          for (final c in fullDeck())
            if (text.contains('$c')) c,
        ];
        expect(open, containsAll(named), reason: text);
      }
    }

    /// The kind of move that ends [steps], and whether its turn began with a
    /// draw from the stock of a card that the move did not throw.
    (Type, bool) kind(List<ReplayStep> steps) {
      final turn = currentHand(steps).turns.last.steps;
      final draw = turn.first;
      final secret =
          draw.action is DrawStock &&
          steps.last.state.hands[draw.seat!].contains(
            drawnCard(draw, draw.seat!),
          );
      return (steps.last.action!.runtimeType, secret);
    }

    test('for every kind of move of whole hands', () {
      final seen = <(Type, bool)>{};
      for (final game in [greedyGame, knockedHand, undercutHand, ginHand]) {
        final steps = game.steps;
        for (var n = 1; n <= steps.length; n++) {
          final soFar = steps.sublist(0, n);
          if (soFar.last.action == null) continue;
          check(soFar);
          seen.add(kind(soFar));
        }
      }
      expect(
        seen,
        containsAll([
          (PassUpcard, false),
          (TakeUpcard, false),
          (TakeDiscard, false),
          (DrawStock, true),
          (Discard, true),
          (Knock, true),
          (Gin, true),
        ]),
      );
    });

    test('for a big gin', () {
      final hand = Card.parseAll('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ Q♣');
      final other = Card.parseAll('7♥ 7♦ 7♣ 8♥ 9♥ 10♥ 6♠ 4♣ 4♥ 3♣');
      final drawn = Card.parse('K♣');
      final rest = [
        for (final c in fullDeck())
          if (![...hand, ...other, drawn].contains(c)) c,
      ];
      final deal = GameState.debug(
        seed: 1,
        handNo: 1,
        dealer: 1,
        turn: 0,
        phase: Phase.draw,
        hands: [hand, other],
        stock: [...rest.skip(1), drawn],
        discardPile: [rest.first],
        scores: const [0, 0],
        handsWon: const [0, 0],
        history: const [],
        takenThisTurn: null,
        lastHand: null,
        finalScores: null,
      );
      final steps = [ReplayStep(state: deal)];
      for (final a in const [DrawStock(), BigGin()]) {
        final before = steps.last.state;
        expect(isLegal(before, a), isTrue);
        steps.add(
          ReplayStep(state: apply(before, a), before: before, action: a),
        );
        check(steps);
      }
      expect(kind(steps), (BigGin, true));
    });
  });
}

extension on Position {
  List<ReplayStep> get steps => replaySteps(seed, actions)!;
}
