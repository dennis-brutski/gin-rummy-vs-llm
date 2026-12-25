import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_engine/gin_engine.dart';

import 'support/positions.dart';

/// Hand 1 of seed 1, in which nobody knocks, until the stock runs out.
List<String> _drawnHand() {
  final ids = <String>[];
  var s = newGame(1);
  while (s.phase != Phase.handOver) {
    final a = legalActions(s)
        .firstWhere((a) => a is PassUpcard || a is DrawStock || a is Discard);
    ids.add(a.id);
    s = apply(s, a);
  }
  return ids;
}

List<String?> _ids(List<ReplayStep> steps) => [
  for (final s in steps) s.action?.id,
];

/// Each turn as its seat and the ids of its moves.
List<String> _turns(ReplayHand hand) => [
  for (final t in hand.turns) '${t.seat}: ${_ids(t.steps).join('; ')}',
];

void main() {
  // Hand 1 is over; hand 2 stopped after both passes, in the middle of a turn.
  const secondHand = ['pass', 'pass', 'draw stock'];
  final drawn = _drawnHand();
  final stopped = replaySteps(1, [...drawn, ...secondHand])!;

  group('the hands of a game', () {
    test('one from each deal to the step before the next', () {
      final hands = replayHands(stopped);
      expect([for (final h in hands) h.number], [1, 2]);
      expect(_ids(hands[0].steps), [null, ...drawn]);
      expect(_ids(hands[1].steps), [null, ...secondHand]);
      expect((hands[0].start, hands[0].end), (0, drawn.length));
      expect(
        (hands[1].start, hands[1].end),
        (drawn.length + 1, stopped.length - 1),
      );
      expect(hands[1].last, same(stopped.last.state));
    });

    test('a drawn hand has a result, without a winner', () {
      final hand = replayHands(stopped).first;
      expect(hand.result!.kind, EndKind.draw);
      expect(hand.result!.winner, isNull);
      expect(hand.endsGame, isFalse);
    });

    test('a hand the game stopped in has no result', () {
      final hand = replayHands(stopped).last;
      // The state still knows how the hand before ended.
      expect(hand.last.lastHand, isNotNull);
      expect(hand.result, isNull);
      expect(hand.endsGame, isFalse);
    });

    test('only the last hand ends the game', () {
      final hands = replayHands(
        replaySteps(greedyGame.seed, greedyGame.actions)!,
      );
      expect([for (final h in hands) h.endsGame], [false, false, false, true]);
      expect([
        for (final h in hands) h.result?.winner,
      ], everyElement(isNotNull));
    });

    test('no steps, no hands', () {
      expect(replayHands(const []), isEmpty);
    });

    test('the current hand is the last one dealt', () {
      expect(_ids(currentHand(stopped).steps), [null, ...secondHand]);
      final ended = stopped.sublist(0, drawn.length + 1);
      expect(currentHand(ended).number, 1);
      expect(currentHand(ended).last.isHandOver, isTrue);
    });
  });

  group('the turns of a hand', () {
    test('each pass is a turn, and so is a draw still in progress', () {
      final hand = currentHand(stopped);
      final first = hand.steps.first.state.turn;
      expect(_turns(hand), [
        '$first: pass',
        '${1 - first}: pass',
        '$first: draw stock',
      ]);
    });

    test('a draw and what follows it are one turn, to the last move', () {
      final turns = replayHands(stopped).first.turns;
      expect([for (final t in turns) ..._ids(t.steps)], drawn);
      for (final (i, t) in turns.skip(2).indexed) {
        expect(t.seat, i.isEven ? 0 : 1);
        expect(_ids(t.steps), ['draw stock', startsWith('discard ')]);
      }
    });

    test('a hand just dealt has none', () {
      expect(currentHand(replaySteps(1, const [])!).turns, isEmpty);
    });
  });

  group("a seat's moves", () {
    test('are its own in this hand only, in order', () {
      final hand = currentHand(stopped);
      final first = hand.steps.first.state.turn;
      expect(_ids(hand.movesOf(first)), ['pass', 'draw stock']);
      expect(_ids(hand.movesOf(1 - first)), ['pass']);
    });

    test('of a drawn hand: the pass, then draws and discards', () {
      final hand = replayHands(stopped).first;
      expect(_ids(hand.movesOf(0)), [
        for (final (i, id) in drawn.indexed)
          if (hand.steps[i + 1].seat == 0) id,
      ]);
      expect(hand.movesOf(0).length + hand.movesOf(1).length, drawn.length);
    });
  });

  group('the card a seat has just drawn', () {
    test('from the stock, for that seat only', () {
      final step = stopped.last;
      final seat = step.seat!;
      expect(drawnCard(step, seat), step.before!.stock.last);
      expect(drawnCard(step, 1 - seat), isNull);
    });

    test('from the discard pile', () {
      final step = replaySteps(
        greedyGame.seed,
        greedyGame.take(1).actions,
      )!.last;
      expect(drawnCard(step, step.seat!), step.before!.discardPile.last);
    });

    test('none after a deal, a pass or a discard', () {
      for (final hand in replayHands(stopped)) {
        for (final step in hand.steps) {
          if (step.action is DrawStock) continue;
          for (final seat in [0, 1]) {
            expect(drawnCard(step, seat), isNull, reason: step.action?.id);
          }
        }
      }
    });
  });

  group("the draw before a seat's last move", () {
    test('of a drawn hand is the last draw of either seat', () {
      final ended = stopped.sublist(0, drawn.length + 1);
      for (final seat in [0, 1]) {
        expect(drawBeforeLastMove(ended, seat), const DrawStock());
      }
    });

    test('none after both passes, nor for a draw with no move after it', () {
      for (final n in [1, 0]) {
        final steps = stopped.sublist(0, stopped.length - n);
        for (final seat in [0, 1]) {
          expect(drawBeforeLastMove(steps, seat), isNull);
        }
      }
    });
  });
}
