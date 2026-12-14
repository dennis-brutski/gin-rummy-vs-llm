import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

/// Returns [DrawStock] in every phase, legal or not.
final class _AlwaysDrawStock implements Player {
  @override
  String get name => 'cheat';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      const Decision(DrawStock());
}

void main() {
  test('random vs random: invariants hold for 300 games', () async {
    for (var seed = 0; seed < 300; seed++) {
      var s = newGame(seed);
      var steps = 0;
      while (s.phase != Phase.gameOver) {
        expect(cardsInPlay(s), 52);
        if (s.phase == Phase.handOver) {
          s = nextHand(s);
          continue;
        }
        final legal = legalActions(s);
        expect(legal, isNotEmpty);
        final v = viewFor(s, s.turn);
        expect(
          v.hand.toSet().intersection(s.hands[1 - s.turn].toSet()),
          isEmpty,
        );
        final d = await RandomPlayer(seed * 31 + steps).decide(v, legal);
        final before = [...s.scores];
        s = apply(s, d.action);
        expect(s.scores[0] >= before[0] && s.scores[1] >= before[1], isTrue);
        expect(++steps, lessThan(20000));
      }
      expect(s.finalScores!.reduce(max), greaterThanOrEqualTo(100));
    }
  });

  test('view hides opponent hand and stock', () {
    final s = newGame(3);
    final v = viewFor(s, 0);
    expect(v.hand, s.hands[0]);
    expect(v.stockCount, s.stock.length);
  });

  test('view shows the public state of the seat', () {
    final s = apply(newGame(3), const PassUpcard());
    final v = viewFor(s, 1);
    expect(v.seat, 1);
    expect(v.hand, s.hands[1]);
    expect(v.discardPile, s.discardPile);
    expect(v.history, s.history);
    expect(v.scores, s.scores);
    expect(v.phase, s.phase);
    expect(v.handNo, s.handNo);
    expect(v.takenThisTurn, isNull);
  });

  test('random ends the hand when it can', () async {
    final knock = [Discard(_k), Knock(_k), Discard(_q)];
    final gin = [...knock, Gin(_q)];
    final s = newGame(1);
    for (var seed = 0; seed < 20; seed++) {
      final v = viewFor(s, 0);
      expect((await RandomPlayer(seed).decide(v, knock)).action, Knock(_k));
      expect((await RandomPlayer(seed).decide(v, gin)).action, Gin(_q));
      expect(
        (await RandomPlayer(seed).decide(v, [...gin, const BigGin()])).action,
        const BigGin(),
      );
    }
  });

  test('random picks among the legal actions', () async {
    final legal = [const DrawStock(), TakeDiscard(_k)];
    final seen = <Action>{};
    for (var seed = 0; seed < 50; seed++) {
      seen.add(
        (await RandomPlayer(seed).decide(viewFor(newGame(1), 0), legal)).action,
      );
    }
    expect(seen, legal.toSet());
    expect(RandomPlayer(1).name, 'random');
  });

  test('playGame returns a winner', () async {
    final r = await playGame([RandomPlayer(1), RandomPlayer(2)], 5);
    expect(r.winner, isNotNull);
    expect(r.players, ['random', 'random']);
    expect(r.seed, 5);
    expect(r.hands, greaterThanOrEqualTo(1));
    expect(r.handResults, hasLength(r.hands));
  });

  test('playGame stops after maxHands with no winner', () async {
    final r = await playGame(
      [RandomPlayer(1), RandomPlayer(2)],
      3,
      maxHands: 1,
    );
    expect(r.winner, isNull);
    expect(r.seed, 3);
    expect(r.hands, 1);
    expect(r.handResults, hasLength(1));
    final hand = r.handResults.single;
    // A decided hand, so a winner taken from it would not be null.
    expect(hand.winner, isNotNull);
    expect(r.finalScores, [
      for (var seat = 0; seat < 2; seat++)
        hand.winner == seat ? hand.points : 0,
    ]);
  });

  test('onDecision sees every decision before it is applied', () async {
    var seen = 0;
    final r = await playGame(
      [RandomPlayer(1), RandomPlayer(2)],
      7,
      onDecision: (before, seat, legal, d) {
        seen++;
        expect(before.turn, seat);
        expect(before.phase, isNot(anyOf(Phase.handOver, Phase.gameOver)));
        expect(legal, legalActions(before));
        expect(legal, contains(d.action));
      },
    );

    // Replay the same game: every applied action counts once.
    var applied = 0;
    var s = newGame(7);
    final players = [RandomPlayer(1), RandomPlayer(2)];
    while (s.phase != Phase.gameOver) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final legal = legalActions(s);
      final d = await players[s.turn].decide(viewFor(s, s.turn), legal);
      s = apply(s, d.action);
      applied++;
    }
    expect(s.finalScores, r.finalScores);
    expect(seen, applied);
  });

  test('playGame rejects an illegal decision', () async {
    final cheat = _AlwaysDrawStock();
    expect(() => playGame([cheat, RandomPlayer(1)], 5), throwsStateError);
  });

  test('greedy self-play: no knock in legalActions has melds', () async {
    for (var seed = 1; seed <= 20; seed++) {
      var s = newGame(seed);
      final players = [GreedyPlayer(), GreedyPlayer()];
      while (s.phase != Phase.gameOver) {
        if (s.phase == Phase.handOver) {
          s = nextHand(s);
          continue;
        }
        final legal = legalActions(s);
        for (final k in legal.whereType<Knock>()) {
          expect(k.melds, isNull, reason: k.id);
        }
        s = apply(
          s,
          (await players[s.turn].decide(viewFor(s, s.turn), legal)).action,
        );
      }
    }
  });
}

final _k = Card(13, Suit.diamonds);
final _q = Card(12, Suit.spades);
