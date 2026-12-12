import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/ui/action_text.dart';
import 'package:gin_engine/gin_engine.dart';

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
}
