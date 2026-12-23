import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/game.dart' show turnsWithoutStockDraw;
import 'package:gin_engine/src/rollout.dart';
import 'package:test/test.dart';

int bits(String cards) => cardsToBits(Card.parseAll(cards));

TurnPoint pointOf(GameState s) => switch (s.phase) {
  Phase.upcard when s.history.isEmpty => TurnPoint.upcard,
  Phase.upcard => TurnPoint.dealerUpcard,
  Phase.draw when s.history.last.action is PassUpcard => TurnPoint.stockDraw,
  Phase.draw => TurnPoint.draw,
  _ => TurnPoint.discard,
};

HandInPlay inPlay(GameState s) => HandInPlay(
  turn: s.turn,
  point: pointOf(s),
  hands: [for (final h in s.hands) cardsToBits(h)],
  stock: [
    for (final c in s.stock) cardsToBits([c]),
  ],
  pile: cardsToBits(s.discardPile),
  top: s.discardPile.isEmpty ? 0 : cardsToBits([s.discardPile.last]),
  thrown: s.history.where((m) => m.action is Discard).length,
  turnsWithoutStockDraw: turnsWithoutStockDraw(s.history),
  taken: s.takenThisTurn == null ? 0 : cardsToBits([s.takenThisTurn!]),
);

/// The points of [seat] once two Carefuls that do not read have ended the hand
/// of [s] through the real engine.
Future<int> playedWithEngine(GameState s, int seat) async {
  final careful = CarefulPlayer(readsOpponent: false);
  while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
    final d = await careful.decide(viewFor(s, s.turn), legalActions(s));
    s = apply(s, d.action);
  }
  final hand = s.lastHand!;
  if (hand.winner == null) return 0;
  return hand.winner == seat ? hand.points : -hand.points;
}

void main() {
  test('plays a hand out as two Carefuls do through the engine', () async {
    const perPoint = 20;
    final positions = {
      for (final p in TurnPoint.values) p: <(GameState, List<Action>)>[],
    };
    for (
      var seed = 0;
      positions.values.any((list) => list.length < perPoint);
      seed++
    ) {
      var count = 0;
      await playGame(
        // Random leaves hands that Careful would never hold, late ones too.
        [CarefulPlayer(), seed.isEven ? RandomPlayer(seed) : PatientPlayer()],
        seed,
        onDecision: (s, _, legal, _) {
          final list = positions[pointOf(s)]!;
          // Every third one, so that all stages of a hand occur.
          if (count++ % 3 == 0 && list.length < perPoint) list.add((s, legal));
        },
      );
    }

    final results = <int>[];
    for (final MapEntry(key: point, value: list) in positions.entries) {
      for (final (i, (s, legal)) in list.indexed) {
        final expected = await playedWithEngine(s, 0);
        results.add(expected);
        final reason = '${point.name}, seed ${s.seed}, hand ${s.handNo}';
        expect(inPlay(s).playOut(0), expected, reason: reason);
        expect(inPlay(s).playOut(1), -expected, reason: reason);

        // And after one given action, whichever it is.
        final action = legal[i % legal.length];
        expect(
          (inPlay(s)..play(action)).playOut(0),
          await playedWithEngine(apply(s, action), 0),
          reason: '$reason, $action',
        );
      }
    }
    expect(results, hasLength(100));
    // The positions cover wins of both seats and drawn hands.
    expect(results, contains(isPositive));
    expect(results, contains(isNegative));
    expect(results, contains(0));
  });

  group('with options', () {
    /// [playedWithEngine], with Carefuls of these [options].
    Future<int> playedWithOptions(
      GameState s,
      int seat,
      CarefulOptions options,
    ) async {
      final careful = CarefulPlayer(readsOpponent: false, options: options);
      while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
        final d = await careful.decide(viewFor(s, s.turn), legalActions(s));
        s = apply(s, d.action);
      }
      final hand = s.lastHand!;
      if (hand.winner == null) return 0;
      return hand.winner == seat ? hand.points : -hand.points;
    }

    HandInPlay withOptions(GameState s, CarefulOptions options) => HandInPlay(
      turn: s.turn,
      point: pointOf(s),
      hands: [for (final h in s.hands) cardsToBits(h)],
      stock: [
        for (final c in s.stock) cardsToBits([c]),
      ],
      pile: cardsToBits(s.discardPile),
      top: s.discardPile.isEmpty ? 0 : cardsToBits([s.discardPile.last]),
      thrown: s.history.where((m) => m.action is Discard).length,
      turnsWithoutStockDraw: turnsWithoutStockDraw(s.history),
      taken: s.takenThisTurn == null ? 0 : cardsToBits([s.takenThisTurn!]),
      scores: s.scores,
      options: options,
    );

    for (final options in [
      const CarefulOptions(endKnockAt: 80),
      const CarefulOptions(savedWeight: 8),
      const CarefulOptions(endKnockAt: 50, savedWeight: 16),
    ]) {
      test('plays out as two such Carefuls through the engine: '
          '${options.label}', () async {
        final positions = <GameState>[];
        var high = 0;
        for (var seed = 0; positions.length < 120; seed++) {
          var count = 0;
          await playGame(
            [CarefulPlayer(), PatientPlayer()],
            seed,
            onDecision: (s, _, _, _) {
              final late = s.scores.any((x) => x >= 50);
              // Every fifth one, and every one once a score is high.
              if ((late || count++ % 5 == 0) && positions.length < 120) {
                positions.add(s);
                if (s.scores.any((x) => x >= 80)) high++;
              }
            },
          );
        }
        expect(high, greaterThan(20));
        for (final s in positions) {
          final reason = 'seed ${s.seed}, hand ${s.handNo}, ${s.scores}';
          expect(
            withOptions(s, options).playOut(0),
            await playedWithOptions(s, 0, options),
            reason: reason,
          );
        }
      });
    }

    test('end80 changes playouts at high scores only', () async {
      const end80 = CarefulOptions(endKnockAt: 80);
      var differs = false;
      for (var seed = 0; seed < 10; seed++) {
        await playGame(
          [CarefulPlayer(), PatientPlayer()],
          seed,
          onDecision: (s, _, _, _) {
            final plain = inPlay(s).playOut(0);
            final ended = withOptions(s, end80).playOut(0);
            if (s.scores.every((x) => x < 80)) {
              expect(ended, plain);
            } else {
              differs |= ended != plain;
            }
          },
        );
      }
      expect(differs, isTrue);
    });
  });

  group('20 turns without a stock draw end the hand as a draw', () {
    for (final (name, from) in [('the deal', 0), ('the middle of them', 13)]) {
      test('at the same move as in the engine, from $name', () async {
        // Both seats take each other's discards.
        for (var seed = 1; seed <= 5; seed++) {
          var s = newGame(seed);
          HandInPlay? hand;
          for (var move = 0; s.phase != Phase.handOver; move++) {
            if (move == from) hand = inPlay(s);
            final reason = 'seed $seed, move $move';
            expect(
              hand?.copy().playOut(0),
              hand == null ? null : await playedWithEngine(s, 0),
              reason: reason,
            );
            final action = legalActions(s).firstWhere(
              (a) => a is TakeUpcard || a is TakeDiscard || a is Discard,
            );
            hand?.play(action);
            s = apply(s, action);
          }
          expect(s.history, hasLength(2 * maxTurnsWithoutStockDraw));
          expect(hand!.playOut(0), 0, reason: 'seed $seed');
        }
      });
    }
  });

  test('a copy is played on its own', () {
    final hand = inPlay(newGame(1));
    final points = hand.copy().playOut(0);
    hand.copy().play(const PassUpcard());
    expect(hand.playOut(0), points);
  });

  group('a discard', () {
    // Seat 0 gets nowhere with its hand; seat 1 waits for the 3♥.
    HandInPlay withStock(List<String> stock) => HandInPlay(
      turn: 0,
      point: TurnPoint.discard,
      hands: [
        bits('K♥ K♦ J♠ 8♣ 7♦ 6♦ 5♣ 4♥ 2♠ A♦ Q♠'),
        bits('A♥ 2♥ 9♣ 10♣ J♣ 5♠ 6♠ 7♠ 8♠ 10♦'),
      ],
      stock: [for (final c in stock) bits(c)],
      pile: bits('K♣'),
      top: bits('K♣'),
      thrown: 0,
      turnsWithoutStockDraw: 0,
    )..play(Discard(Card.parse('Q♠')));

    test('that leaves 2 cards in the stock ends the hand as a draw', () {
      expect(withStock(['9♦', '3♥']).playOut(0), 0);
    });

    test('that leaves 3 lets the other seat play', () {
      // Gin: 25 and the deadwood of seat 0, which holds no meld.
      expect(withStock(['9♦', '9♥', '3♥']).playOut(1), 25 + 63);
    });
  });
}
