import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/action_text.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/ui/hand_history.dart';
import 'package:gin_engine/gin_engine.dart';

/// Plays from `newGame(seed)`: each of [picks] chooses the next action from
/// the legal ones. Returns the action ids played.
List<String> _play(int seed, List<Action Function(GameState s)> picks) {
  var s = newGame(seed);
  final ids = <String>[];
  for (final pick in picks) {
    final a = pick(s);
    expect(isLegal(s, a), isTrue, reason: '${a.id} is not legal');
    ids.add(a.id);
    s = apply(s, a);
  }
  return ids;
}

Action _pass(GameState s) => const PassUpcard();
Action _stock(GameState s) => const DrawStock();
Action _take(GameState s) => TakeDiscard(s.discardPile.last);
Action _discardFirst(GameState s) =>
    Discard(s.hands[s.turn].firstWhere((c) => c != s.takenThisTurn));

void main() {
  group('handHistory', () {
    test('lists turns newest first with their move numbers', () {
      final steps = replaySteps(
        1,
        _play(1, [_pass, _pass, _stock, _discardFirst, _take, _discardFirst]),
      )!;
      final rows = handHistory(steps);
      expect([for (final r in rows) r.number], [4, 3, 2, 1]);
      final first = steps[1].before!;
      final upcard = first.discardPile.last;
      expect(rows[3].seat, first.turn);
      expect(rows[3].text, 'Passed on the upcard $upcard');
      expect(rows[2].seat, 1 - first.turn);
      expect(rows[2].text, 'Passed on the upcard $upcard');
    });

    test('a stock draw never names the card drawn', () {
      final steps = replaySteps(
        1,
        _play(1, [_pass, _pass, _stock, _discardFirst]),
      )!;
      final draw = steps[3];
      expect(draw.action, const DrawStock());
      final drawn = draw.state.hands[draw.seat!].firstWhere(
        (c) => !draw.before!.hands[draw.seat!].contains(c),
      );
      final discarded = steps.last.state.discardPile.last;
      final row = handHistory(steps).first;
      expect(row.text, 'Drew from the stock, discarded $discarded');
      expect(row.parts, isNot(contains(drawn)));
      expect(row.parts, contains(discarded));
    });

    test('a discard pickup names the card taken', () {
      final steps = replaySteps(
        1,
        _play(1, [_pass, _pass, _stock, _discardFirst, _take, _discardFirst]),
      )!;
      final taken = steps[4].state.discardPile.last;
      final discarded = steps.last.state.discardPile.last;
      final row = handHistory(steps).first;
      expect(row.text, 'Took $taken from the discard, discarded $discarded');
      expect(row.parts, containsAllInOrder([taken, discarded]));
    });

    test('a turn still in progress shows its draw', () {
      final steps = replaySteps(1, _play(1, [_pass, _pass, _stock]))!;
      expect(handHistory(steps).first.text, 'Drew from the stock');
    });

    test('a taken upcard names the card', () {
      final steps = replaySteps(
        1,
        _play(1, [(s) => TakeUpcard(s.discardPile.last), _discardFirst]),
      )!;
      final upcard = steps.first.state.discardPile.last;
      final discarded = steps.last.state.discardPile.last;
      final rows = handHistory(steps);
      expect(rows, hasLength(1));
      expect(rows.first.number, 1);
      expect(
        rows.first.text,
        'Took $upcard from the discard, discarded $discarded',
      );
    });

    test('a turn carries the reason of its moves, the latest one', () {
      final ids = _play(1, [_pass, _pass, _stock, _discardFirst]);
      final steps = replaySteps(
        1,
        ids,
        reasons: {(1, 0): 'Nothing for me', (1, 2): 'Hoping', (1, 3): 'Junk'},
      )!;
      final rows = handHistory(steps);
      expect(rows[0].reason, 'Junk');
      expect(rows[1].reason, isNull);
      expect(rows[2].reason, 'Nothing for me');
    });

    test('only the current hand, from its deal on', () {
      final steps = replaySteps(1, _play(1, [_pass, _pass, _stock]))!;
      final hand = steps.last.state;
      final next = [
        ...steps,
        ReplayStep(state: newGame(2)),
        ReplayStep(
          state: apply(newGame(2), const PassUpcard()),
          before: newGame(2),
          action: const PassUpcard(),
        ),
      ];
      expect(hand.history, isNotEmpty);
      final rows = handHistory(next);
      expect(rows, hasLength(1));
      expect(rows.first.number, 1);
    });

    test('knock and gin say how the hand ended', () {
      const q = Card(12, Suit.spades);
      expect(
        describeTurn(const [DrawStock(), Knock(q)]).join(),
        'Drew from the stock, knocked with Q♠',
      );
      expect(
        describeTurn(const [TakeDiscard(q), Gin(Card(1, Suit.hearts))]).join(),
        'Took Q♠ from the discard, went gin with A♥',
      );
      expect(
        describeTurn(const [DrawStock(), BigGin()]).join(),
        'Drew from the stock, big gin',
      );
    });
  });
}
