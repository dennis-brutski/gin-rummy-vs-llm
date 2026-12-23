import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/net_hand.dart';
import 'package:test/test.dart';

Card c(String text) => Card.parse(text);
int bit(Card card) => cardsToBits([card]);
int idx(String card) => bit(c(card)).bitLength - 1;

/// One layer of random weights.
NetWeights randomNet(int inputs, int outputs, int seed) {
  final random = Random(seed);
  Float64List values(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) random.nextDouble() - .5,
  ]);
  return NetWeights([(w: values(inputs * outputs), b: values(outputs))]);
}

/// One layer that gives [bias] by output, 0 elsewhere, plus [weights] by
/// (output, input).
NetWeights fixedNet(
  int inputs,
  int outputs,
  Map<int, double> bias, [
  Map<(int, int), double> weights = const {},
]) {
  final w = Float64List(inputs * outputs);
  weights.forEach((at, v) => w[at.$1 * inputs + at.$2] = v);
  final b = Float64List(outputs);
  bias.forEach((o, v) => b[o] = v);
  return NetWeights([(w: w, b: b)]);
}

/// Mostly plays what Careful would, and otherwise lets every input count.
NetWeights nearCareful() {
  final random = Random(7);
  final w = Float64List(netInputs * netOutputs);
  for (var i = 0; i < w.length; i++) {
    w[i] = (random.nextDouble() - .5) / 2;
  }
  for (var o = 0; o < netOutputs; o++) {
    w[o * netInputs + NetInput.carefulMove.start + o] += 3;
  }
  return NetWeights([(w: w, b: Float64List(netOutputs))]);
}

/// Takes the top card and throws a card whenever it can, so that no hand
/// between two of it ends.
final NetWeights neverEnds = fixedNet(netInputs, netOutputs, {
  2: 50,
  for (var o = 55; o < netOutputs; o++) o: -50,
});

FastHand fastHandOf(GameState s) => FastHand.of(
  viewFor(s, s.turn),
  legalActions(s),
  opponent: cardsToBits(s.hands[1 - s.turn]),
  stock: [for (final card in s.stock) bit(card)],
);

/// Seat 0 may knock with 3 points, at 95 to 0.
final knockView = PlayerView(
  seat: 0,
  hand: Card.parseAll('A♠ 2♠ 3♠ 7♥ 7♦ 7♣ J♥ Q♥ K♥ 3♦ K♣'),
  discardPile: Card.parseAll('5♦'),
  stockCount: 30,
  history: const [
    (seat: 0, action: PassUpcard()),
    (seat: 1, action: PassUpcard()),
    (seat: 0, action: DrawStock()),
  ],
  scores: const [95, 0],
  phase: Phase.discard,
  handNo: 1,
  takenThisTurn: null,
);
final knockLegal = <Action>[
  for (final card in knockView.hand) Discard(card),
  Knock(c('3♦')),
  Knock(c('K♣')),
];

void main() {
  group('FastHand', () {
    // Careful plays sensible hands to a knock or gin; random moves reach
    // the rest: refused gins, passes, hands that run out of stock.
    for (final (name, chance) in [('Careful', 0.0), ('random', 0.7)]) {
      test('allows, shows and scores what the engine does, over whole '
          'games of $name moves', () {
        final random = Random(3);
        final careful = CarefulPlayer();
        final net = randomNet(netInputs, netOutputs, 1);
        final bot = NetPlayer.withWeights(net);
        final ends = <EndKind>{};
        for (var seed = 1; seed <= 15; seed++) {
          var s = newGame(seed);
          while (s.phase != Phase.gameOver && s.handNo <= 40) {
            var fast = fastHandOf(s);
            while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
              // Now and then start again from the view, as a search does.
              if (random.nextInt(7) == 0) fast = fastHandOf(s);
              final legal = legalActions(s);
              final view = viewFor(s, s.turn);
              final where = 'seed $seed, hand ${s.handNo}, ${s.history}';
              expect(fast.points, isNull, reason: where);
              expect(fast.turn, s.turn, reason: where);
              expect(
                fast.legalMoves().toSet(),
                legal.map(netActionIndex).toSet(),
                reason: where,
              );
              expect(fast.features(), netFeatures(view, legal), reason: where);
              expect(
                fast.choose(net),
                netActionIndex(bot.decideNow(view, legal).action),
                reason: where,
              );
              final action = random.nextDouble() < chance
                  ? legal[random.nextInt(legal.length)]
                  : careful.decideNow(view, legal).action;
              fast.play(netActionIndex(action));
              s = apply(s, action);
            }
            final r = s.lastHand!;
            ends.add(r.kind);
            expect(fast.points, r.winner == 1 ? -r.points : r.points);
            if (s.phase == Phase.handOver) s = nextHand(s);
          }
        }
        expect(ends, containsAll([EndKind.knock, EndKind.gin]));
        if (chance > 0) expect(ends, contains(EndKind.draw));
      });
    }

    test('a copy plays on without changing the original', () {
      final s = newGame(2);
      final hand = fastHandOf(s);
      final before = hand.features();
      hand.copy()
        ..play(NetOutput.take.start)
        ..playOut(randomNet(netInputs, netOutputs, 4), 0);
      expect(hand.features(), before);
      expect(hand.points, isNull);
    });

    test('playOut gives the points of the seat asked', () {
      final net = randomNet(netInputs, netOutputs, 22);
      final results = [
        for (var seed = 1; seed <= 20; seed++)
          for (final seat in [0, 1])
            fastHandOf(newGame(seed)).playOut(net, seat),
      ];
      for (var i = 0; i < results.length; i += 2) {
        expect(results[i], -results[i + 1]);
      }
      expect(results.toSet().length, greaterThan(2));
    });

    for (final (name, from) in [('the deal', 0), ('the middle of them', 13)]) {
      test('20 turns without a stock draw are a draw at the same move as in '
          'the engine, from $name', () {
        // Both seats take each other's discards.
        for (var seed = 1; seed <= 5; seed++) {
          var s = newGame(seed);
          FastHand? fast;
          for (var move = 0; s.phase != Phase.handOver; move++) {
            if (move == from) fast = fastHandOf(s);
            expect(fast?.points, isNull, reason: 'seed $seed, move $move');
            final action = legalActions(s).firstWhere(
              (a) => a is TakeUpcard || a is TakeDiscard || a is Discard,
            );
            fast?.play(netActionIndex(action));
            s = apply(s, action);
          }
          expect(s.history, hasLength(2 * maxTurnsWithoutStockDraw));
          expect(fast!.points, 0, reason: 'seed $seed');
        }
      });
    }

    test('a playout in which nobody draws from the stock ends as a draw after '
        '20 turns', () {
      final hand = fastHandOf(newGame(1));
      final played = hand.copy();
      for (var move = 0; move < 2 * maxTurnsWithoutStockDraw; move++) {
        expect(played.points, isNull, reason: 'move $move');
        played.play(played.choose(neverEnds));
      }
      expect(played.points, 0);
      expect(hand.playOut(neverEnds, 0), 0);
    });
  });

  group('imagineDeals', () {
    test('every hand has 10 cards, the known ones among them, and with its '
        'stock is made of the unseen cards', () async {
      final net = randomNet(dealInputs, dealOutputs, 5);
      final random = Random(1);
      var withKnown = 0;
      await playGame(
        [CarefulPlayer(), GreedyPlayer()],
        5,
        onDecision: (s, seat, _, _) {
          final view = viewFor(s, seat);
          final known = cardsToBits(knownOpponentCards(view));
          final unseen = unseenCards(view);
          if (known != 0) withKnown++;
          final deals = imagineDeals(view, net, count: 3, random: random);
          expect(deals, hasLength(3));
          for (final (:hand, :stock) in deals) {
            expect(bitsToCards(hand), hasLength(10));
            expect(hand & known, known);
            expect(hand & ~known & ~unseen, 0);
            expect(stock, hasLength(view.stockCount));
            expect(stock.fold(0, (a, b) => a | b), unseen & ~hand);
          }
        },
      );
      expect(withKnown, greaterThan(5));
    });

    test('the network sees the cards dealt so far and how many are left', () {
      final s = newGame(3);
      final view = viewFor(s, s.turn);
      final [a, b, x, ...] = [
        for (final card in bitsToCards(unseenCards(view)))
          bit(card).bitLength - 1,
      ];
      final net = fixedNet(
        dealInputs,
        dealOutputs,
        // a is always dealt; x never, but for the weight below.
        {a: 50, x: -500},
        {
          (b, guessInputs + a): 100, // b follows a
          (x, guessInputs + 52): 1000, // x while many cards are left
        },
      );
      for (final (:hand, stock: _) in imagineDeals(
        view,
        net,
        count: 30,
        random: Random(2),
      )) {
        for (final card in [a, b, x]) {
          expect(hand & 1 << card, isNot(0));
        }
      }
    });

    test('draws by the softmax of the scores', () {
      final s = newGame(3);
      final view = viewFor(s, s.turn);
      final cards = bitsToCards(unseenCards(view));
      // Among 41 unseen cards the last is 40 times as likely as another: the
      // first draw gives it half the time, ten draws almost always.
      final favoured = bit(cards.last);
      final net = fixedNet(dealInputs, dealOutputs, {
        favoured.bitLength - 1: log(4),
      });
      final deals = imagineDeals(view, net, count: 4000, random: Random(4));
      final held = deals.where((d) => d.hand & favoured != 0).length / 4000;
      var missed = 1.0;
      for (var left = 40; left > 30; left--) {
        missed *= left / (left + 4);
      }
      expect(held, closeTo(1 - missed, 0.03));
    });
  });

  group('NetSearchPlayer', () {
    final dealing = randomNet(dealInputs, dealOutputs, 6);
    NetSearchPlayer player(
      NetWeights net, {
      int deals = 6,
      int mostDeals = 12,
      double margin = 1.5,
      int cores = 1,
    }) => NetSearchPlayer(
      net: net,
      dealing: dealing,
      seed: 8,
      deals: deals,
      mostDeals: mostDeals,
      margin: margin,
      cores: cores,
    );
    final discardK = NetOutput.discard.start + idx('K♣');

    test('60 to 960 deals and a margin of 1.5 are the defaults', () {
      final p = NetSearchPlayer(net: neverEnds, dealing: dealing, seed: 1);
      expect(
        (p.deals, p.mostDeals, p.margin, p.name),
        (60, 960, 1.5, 'neural-search'),
      );
    });

    test('goes gin when it can, whatever the network says', () async {
      final p = player(neverEnds);
      final gin = Gin(c('K♣'));
      expect(
        (await p.decide(knockView, [
          Discard(c('K♣')),
          Knock(c('3♦')),
          gin,
        ])).action,
        gin,
      );
      expect(
        (await p.decide(knockView, [
          Discard(c('K♣')),
          gin,
          const BigGin(),
        ])).action,
        const BigGin(),
      );
    });

    test('plays the only legal move', () async {
      expect(
        (await player(neverEnds).decide(knockView, [const DrawStock()])).action,
        const DrawStock(),
      );
    });

    test('compares the 4 best moves, the best first', () {
      final net = fixedNet(netInputs, netOutputs, {
        for (final (i, card) in knockView.hand.indexed)
          NetOutput.discard.start + bit(card).bitLength - 1: i / 10,
      });
      final legal = knockLegal.whereType<Discard>().toList();
      expect(player(net).compared(knockView, legal), [
        for (final card in knockView.hand.reversed.take(4)) Discard(card),
      ]);
    });

    test('leaves out moves with less than 1% chance', () {
      final net = fixedNet(netInputs, netOutputs, {
        discardK: 10,
        NetOutput.discard.start + idx('3♦'): 9,
      });
      final legal = knockLegal.whereType<Discard>().toList();
      expect(player(net).compared(knockView, legal), [
        Discard(c('K♣')),
        Discard(c('3♦')),
      ]);
    });

    test('always compares the best knock and the best discard', () {
      final knocks = {NetOutput.knock.start + idx('K♣'): 1.0};
      expect(
        player(fixedNet(netInputs, netOutputs, {discardK: 50, ...knocks}))
            .compared(knockView, knockLegal),
        [Discard(c('K♣')), Knock(c('K♣'))],
      );
      expect(
        player(
          fixedNet(netInputs, netOutputs, {
            discardK: 1,
            NetOutput.knock.start + idx('K♣'): 50,
          }),
        ).compared(knockView, knockLegal),
        [Knock(c('K♣')), Discard(c('K♣'))],
      );
    });

    test('takes a move that clearly wins more over the favourite', () async {
      // After a discard its playouts are draws; the knock wins the game.
      final net = fixedNet(netInputs, netOutputs, {
        ...neverEnds.layers.single.b.asMap(),
        discardK: 50,
        NetOutput.knock.start + idx('K♣'): -49,
      });
      expect(
        (await player(net).decide(knockView, knockLegal)).action,
        Knock(c('K♣')),
      );
    });

    test('keeps the favourite when nothing leads', () async {
      final discards = knockLegal.whereType<Discard>().toList();
      final net = fixedNet(netInputs, netOutputs, {
        ...neverEnds.layers.single.b.asMap(),
        for (final d in discards) netActionIndex(d): 49,
        discardK: 50,
      });
      expect(player(net).compared(knockView, discards), hasLength(4));
      // Each compared discard leads to the same draw, so no lead at all.
      expect(
        (await player(net).decide(knockView, discards)).action,
        Discard(c('K♣')),
      );
    });

    test('plays out more deals only while moves are close, on any cores', () async {
      // Rounds of 4, 4 and 8 deals see the same deals as one round of 16. With
      // a huge margin all are played, with a tiny one the first decides.
      final net = randomNet(netInputs, netOutputs, 2);
      var stopped = 0;
      final positions = <(PlayerView, List<Action>)>[];
      await playGame(
        [CarefulPlayer(), CarefulPlayer()],
        3,
        maxHands: 1,
        onDecision: (s, seat, legal, _) =>
            positions.add((viewFor(s, seat), legal)),
      );
      // Every fourth position, to save time.
      for (var i = 0; i < positions.length; i += 4) {
        final (view, legal) = positions[i];
        Future<Action> pick(
          int deals,
          int mostDeals,
          double margin, {
          int cores = 1,
        }) async => (await player(
          net,
          deals: deals,
          mostDeals: mostDeals,
          margin: margin,
          cores: cores,
        ).decide(view, legal)).action;
        final first = await pick(4, 4, 1.5);
        final last = await pick(16, 16, 1.5);
        expect(await pick(4, 16, 1e9), last);
        expect(await pick(4, 16, 1e9, cores: 3), last);
        if (first != last && await pick(4, 16, -1e9) == first) stopped++;
      }
      expect(stopped, greaterThan(0));
    });

    test('the same seed and position give the same move', () async {
      final net = randomNet(netInputs, netOutputs, 2);
      final played = <(PlayerView, List<Action>, Action)>[];
      await playGame(
        [player(net), GreedyPlayer()],
        3,
        maxHands: 3,
        onDecision: (s, seat, legal, d) {
          if (seat != 0) return;
          played.add((viewFor(s, 0), legal, d.action));
        },
      );
      expect(played, hasLength(greaterThan(5)));
      for (final (view, legal, action) in played) {
        expect((await player(net).decide(view, legal)).action, action);
      }
    });

    test('plays the pinned moves', () async {
      const path = 'test/look_ahead/pinned.jsonl';
      final net = nearCareful();
      await for (final line in readPositionLines(path, File(path).openRead())) {
        final s = line.state;
        final d = await player(
          net,
          deals: 20,
          mostDeals: 40,
        ).decide(viewFor(s, s.turn), line.legal);
        expect(
          d.action.id,
          line.fields['neural_search'],
          reason: 'line ${line.number}',
        );
      }
    });

    test('plays a whole game, all moves legal', () async {
      final net = randomNet(netInputs, netOutputs, 2);
      // playGame throws a StateError on an illegal move.
      final record = await playGame([player(net), GreedyPlayer()], 4);
      expect(record.winner, isNotNull);
    });
  });
}
