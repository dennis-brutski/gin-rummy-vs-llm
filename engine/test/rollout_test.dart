import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/rollout.dart';
import 'package:gin_engine/src/rollout_moves.dart';
import 'package:test/test.dart';

import 'look_ahead/nets.dart';

int bits(String cards) => cardsToBits(Card.parseAll(cards));

/// Where in a turn [s] stands.
String pointOf(GameState s) => switch (s.phase) {
  Phase.upcard when s.history.isEmpty => 'upcard',
  Phase.upcard => 'dealer upcard',
  Phase.draw when s.history.last.action is PassUpcard => 'stock draw',
  final phase => phase.name,
};

FastHand inPlay(GameState s) => FastHand.of(
  SeatKnowledge.of(viewFor(s, s.turn)),
  legalActions(s),
  opponent: cardsToBits(s.hands[1 - s.turn]),
  stock: [
    for (final card in s.stock) cardsToBits([card]),
  ],
  forNetwork: true,
);

final careful = carefulMoves();

/// Takes the top card if it may, and otherwise throws a card.
Action takeOrThrow(GameState s) =>
    legalActions(s)
        .firstWhere((a) => a is TakeUpcard || a is TakeDiscard || a is Discard);

/// The points of [seat] once two Carefuls that do not read have ended the hand
/// of [s] through the real engine.
Future<int> playedWithEngine(GameState s, int seat) async {
  final bot = CarefulPlayer(readsOpponent: false);
  while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
    final d = await bot.decide(viewFor(s, s.turn), legalActions(s));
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
      for (final p in [
        'upcard',
        'dealer upcard',
        'draw',
        'stock draw',
        'discard',
      ])
        p: <(GameState, List<Action>)>[],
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
        final reason = '$point, seed ${s.seed}, hand ${s.handNo}';
        expect(inPlay(s).playOut(careful, 0), expected, reason: reason);
        expect(inPlay(s).playOut(careful, 1), -expected, reason: reason);

        // And after one given action, whichever it is.
        final action = legal[i % legal.length];
        expect(
          (inPlay(s)..play(netActionIndex(action))).playOut(careful, 0),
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
      final bot = CarefulPlayer(readsOpponent: false, options: options);
      while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
        final d = await bot.decide(viewFor(s, s.turn), legalActions(s));
        s = apply(s, d.action);
      }
      final hand = s.lastHand!;
      if (hand.winner == null) return 0;
      return hand.winner == seat ? hand.points : -hand.points;
    }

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
            inPlay(s).playOut(carefulMoves(options), 0),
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
            final plain = inPlay(s).playOut(careful, 0);
            final ended = inPlay(s).playOut(carefulMoves(end80), 0);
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

  test('starts from the deal as from the view of who begins', () {
    for (var seed = 1; seed <= 20; seed++) {
      final s = newGame(seed);
      final hand = FastHand.dealt(s);
      expect(hand.turn, s.turn);
      expect(hand.legalMoves(), inPlay(s).legalMoves());
      expect(hand.playOut(careful, 0), inPlay(s).playOut(careful, 0));
    }
  });

  // Careful plays sensible hands to a knock or gin, Patient to gin; random
  // moves reach the rest: refused gins, passes, hands that run out of stock.
  for (final (name, Player bot, chance, expected) in [
    ('Careful', CarefulPlayer(), 0.0, [EndKind.knock, EndKind.gin]),
    ('Patient', PatientPlayer(), 0.0, [EndKind.gin]),
    (
      'random',
      CarefulPlayer(),
      0.7,
      [EndKind.knock, EndKind.gin, EndKind.draw],
    ),
  ]) {
    test('allows, shows and scores what the engine does, over whole '
        'games of $name moves', () async {
      final random = Random(3);
      final net = randomNet(netInputs, netOutputs, 1);
      final netMove = netMoves(net);
      final netBot = NetPlayer.withWeights(net);
      final carefulBot = CarefulPlayer(readsOpponent: false);
      final ends = <EndKind>{};
      for (var seed = 1; seed <= 15; seed++) {
        var s = newGame(seed);
        while (s.phase != Phase.gameOver && s.handNo <= 40) {
          var hand = inPlay(s);
          while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
            // Now and then start again from the view, as a search does.
            if (random.nextInt(7) == 0) hand = inPlay(s);
            final legal = legalActions(s);
            final view = viewFor(s, s.turn);
            final where = 'seed $seed, hand ${s.handNo}, ${s.history}';
            expect(hand.points, isNull, reason: where);
            expect(hand.turn, s.turn, reason: where);
            expect(
              hand.legalMoves().toSet(),
              legal.map(netActionIndex).toSet(),
              reason: where,
            );
            expect(
              fastNetFeatures(hand),
              netFeatures(view, legal),
              reason: where,
            );
            for (final (move, action) in [
              (netMove(hand), netBot.decideNow(view, legal).action),
              (careful(hand), carefulBot.decideNow(view, legal).action),
            ]) {
              expect(move, netActionIndex(action), reason: where);
            }
            final action = random.nextDouble() < chance
                ? legal[random.nextInt(legal.length)]
                : (await bot.decide(view, legal)).action;
            hand.play(netActionIndex(action));
            s = apply(s, action);
          }
          final r = s.lastHand!;
          ends.add(r.kind);
          expect(hand.points, r.winner == 1 ? -r.points : r.points);
          expect(hand.legalMoves(), isEmpty);
          if (s.phase == Phase.handOver) s = nextHand(s);
        }
      }
      expect(ends, containsAll(expected));
    });
  }

  group('20 turns without a stock draw', () {
    for (final (name, from) in [('the deal', 0), ('the middle of them', 13)]) {
      test(
        'are a draw at the same move as in the engine, from $name',
        () async {
          // Both seats take each other's discards.
          for (var seed = 1; seed <= 5; seed++) {
            var s = newGame(seed);
            FastHand? hand;
            for (var move = 0; s.phase != Phase.handOver; move++) {
              if (move == from) hand = inPlay(s);
              final reason = 'seed $seed, move $move';
              expect(hand?.points, isNull, reason: reason);
              expect(
                hand?.copy().playOut(careful, 0),
                hand == null ? null : await playedWithEngine(s, 0),
                reason: reason,
              );
              final action = takeOrThrow(s);
              hand?.play(netActionIndex(action));
              s = apply(s, action);
            }
            expect(s.history, hasLength(2 * maxTurnsWithoutStockDraw));
            expect(hand!.points, 0, reason: 'seed $seed');
          }
        },
      );
    }

    test('end a playout in which the network always takes the top card', () {
      final hand = inPlay(newGame(1));
      final moves = netMoves(neverEnds);
      final played = hand.copy();
      for (var move = 0; move < 2 * maxTurnsWithoutStockDraw; move++) {
        expect(played.points, isNull, reason: 'move $move');
        played.play(moves(played));
      }
      expect(played.points, 0);
      expect(hand.playOut(moves, 0), 0);
    });
  });

  test('a copy is played on its own', () {
    final hand = inPlay(newGame(1));
    final points = hand.copy().playOut(careful, 0);
    hand.copy().play(NetOutput.pass.start);
    expect(hand.playOut(careful, 0), points);
  });

  test('a copy plays on without changing the original', () {
    final hand = inPlay(newGame(2));
    final before = fastNetFeatures(hand);
    hand.copy()
      ..play(NetOutput.take.start)
      ..playOut(netMoves(randomNet(netInputs, netOutputs, 4)), 0);
    expect(fastNetFeatures(hand), before);
    expect(hand.points, isNull);
  });

  test('playOut gives the points of the seat asked', () {
    final moves = netMoves(randomNet(netInputs, netOutputs, 22));
    final results = [
      for (var seed = 1; seed <= 20; seed++)
        for (final seat in [0, 1]) inPlay(newGame(seed)).playOut(moves, seat),
    ];
    for (var i = 0; i < results.length; i += 2) {
      expect(results[i], -results[i + 1]);
    }
    expect(results.toSet().length, greaterThan(2));
  });

  group('a discard', () {
    // Seat 0 gets nowhere with its hand; seat 1 waits for the 3♥.
    final view = PlayerView(
      seat: 0,
      hand: Card.parseAll('K♥ K♦ J♠ 8♣ 7♦ 6♦ 5♣ 4♥ 2♠ A♦ Q♠'),
      discardPile: Card.parseAll('K♣'),
      stockCount: 3,
      history: const [],
      scores: const [0, 0],
      phase: Phase.discard,
      handNo: 1,
      takenThisTurn: null,
    );
    FastHand withStock(List<String> stock) => FastHand.of(
      SeatKnowledge.of(view),
      [for (final card in view.hand) Discard(card)],
      opponent: bits('A♥ 2♥ 9♣ 10♣ J♣ 5♠ 6♠ 7♠ 8♠ 10♦'),
      stock: [for (final c in stock) bits(c)],
    )..play(netActionIndex(Discard(Card.parse('Q♠'))));

    test('that leaves 2 cards in the stock ends the hand as a draw', () {
      expect(withStock(['9♦', '3♥']).playOut(careful, 0), 0);
    });

    test('that leaves 3 lets the other seat play', () {
      // Gin: 25 and the deadwood of seat 0, which holds no meld.
      expect(withStock(['9♦', '9♥', '3♥']).playOut(careful, 1), 25 + 63);
    });
  });
}
