import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/win_chances.dart';
import 'package:test/test.dart';

import 'look_ahead/nets.dart';

Card c(String text) => Card.parse(text);
int bit(Card card) => cardsToBits([card]);
int idx(String card) => bit(c(card)).bitLength - 1;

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

/// A dealing network that counts how often it is asked for the first card of a
/// deal, when none is dealt yet, and for a later one.
base class _CountingNet extends NetWeights {
  _CountingNet(super.layers);

  int starts = 0;
  int firstCards = 0;
  int laterCards = 0;
  final _withCards = Set<Float32x4List>.identity();

  @override
  Float32x4List firstSums(Float64List input) {
    starts++;
    return super.firstSums(input);
  }

  @override
  void addInput(Float32x4List sums, int input, double value) {
    if (input != DealInput.left.start) _withCards.add(sums);
    super.addInput(sums, input, value);
  }

  @override
  Float64List forwardFrom(Float32x4List sums) {
    _withCards.contains(sums) ? laterCards++ : firstCards++;
    return super.forwardFrom(sums);
  }
}

/// A dealing network that keeps, each time it is asked for scores, the cards
/// dealt until then (bits) and the scores it gave.
base class _RecordingNet extends NetWeights {
  _RecordingNet(super.layers);

  final asked = <({int dealt, Float64List scores})>[];
  final _dealt = Map<Float32x4List, int>.identity();

  @override
  void addInput(Float32x4List sums, int input, double value) {
    final card = input - DealInput.dealt.start;
    if (card >= 0 && card < 52) {
      _dealt[sums] = (_dealt[sums] ?? 0) | 1 << card;
    }
    super.addInput(sums, input, value);
  }

  @override
  Float64List forwardFrom(Float32x4List sums) {
    final scores = super.forwardFrom(sums);
    asked.add((dealt: _dealt[sums] ?? 0, scores: scores));
    return scores;
  }
}

/// Two layers of random weights for the dealing network.
NetWeights _deepDealing() {
  final random = Random(31);
  Float64List values(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) random.nextDouble() - .5,
  ]);
  return NetWeights([
    (w: values(dealInputs * 30), b: values(30)),
    (w: values(30 * dealOutputs), b: values(dealOutputs)),
  ]);
}

/// Legal moves that tell [port] of each isolate that plays from them, when it
/// first does and when it ends.
class _Watched extends UnmodifiableListView<Action> {
  _Watched(super.moves, this.port);

  final SendPort port;

  /// Whether this isolate need not be told of (any more).
  static bool told = false;

  @override
  Action operator [](int index) {
    if (!told) {
      told = true;
      Isolate.current.addOnExitListener(port, response: 'gone');
      port.send('works');
    }
    return super[index];
  }
}

/// The first position of a game with a choice between the stock and the pile:
/// only there do playouts read the legal moves.
(PlayerView, List<Action>) _drawPosition() {
  var s = newGame(3);
  while (true) {
    final view = viewFor(s, s.turn);
    final legal = legalActions(s);
    if (s.phase == Phase.draw && legal.length > 1) return (view, legal);
    s = apply(s, CarefulPlayer().actionFor(SeatKnowledge.of(view), legal));
  }
}

/// Decides on 3 cores between moves of [legal] in the [_drawPosition], over
/// more rounds than will ever end.
Future<void> _decideForEver(_Watched legal) async {
  _Watched.told = true;
  await NetSearchPlayer(
    net: randomNet(netInputs, netOutputs, 2),
    dealing: randomNet(dealInputs, dealOutputs, 6),
    seed: 8,
    mostDeals: 1 << 40,
    margin: 1e9,
    cores: 3,
  ).lookAhead(_drawPosition().$1, legal);
}

/// Results of a part in which a knock always wins and any other move loses.
List<List<int>> _knocksWin(DealsPart part) => [
  for (final move in part.moves)
    List.filled(part.count, move is Knock ? WinChances.certain : 0),
];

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
  group('ViewDealer', () {
    test('every hand has 10 cards, the known ones among them, and with its '
        'stock is made of the unseen cards', () async {
      final net = randomNet(dealInputs, dealOutputs, 5);
      var withKnown = 0;
      await playGame(
        [CarefulPlayer(), GreedyPlayer()],
        5,
        onDecision: (s, seat, _, _) {
          final view = viewFor(s, seat);
          final known = cardsToBits(knownOpponentCards(view));
          final seen = SeatKnowledge.of(view);
          final unseen = seen.unseen;
          if (known != 0) withKnown++;
          final dealer = ViewDealer(seen, net, seed: 1);
          for (final (:hand, :stock) in [
            for (var n = 0; n < 3; n++) dealer.deal(n),
          ]) {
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
      final seen = SeatKnowledge.of(viewFor(s, s.turn));
      final [a, b, x, ...] = [
        for (final card in bitsToCards(seen.unseen)) bit(card).bitLength - 1,
      ];
      final net = fixedNet(
        dealInputs,
        dealOutputs,
        // a is always dealt; x never, but for the weight below.
        {a: 50, x: -500},
        {
          (b, DealInput.dealt.start + a): 100, // b follows a
          (x, DealInput.left.start): 1000, // x while many cards are left
        },
      );
      final dealer = ViewDealer(seen, net, seed: 2);
      for (var n = 0; n < 30; n++) {
        final hand = dealer.deal(n).hand;
        for (final card in [a, b, x]) {
          expect(hand & 1 << card, isNot(0));
        }
      }
    });

    test('draws by the softmax of the scores', () {
      final s = newGame(3);
      final seen = SeatKnowledge.of(viewFor(s, s.turn));
      final cards = bitsToCards(seen.unseen);
      // Among 41 unseen cards the last is 40 times as likely as another: the
      // first draw gives it half the time, ten draws almost always.
      final favoured = bit(cards.last);
      final net = fixedNet(dealInputs, dealOutputs, {
        favoured.bitLength - 1: log(4),
      });
      final dealer = ViewDealer(seen, net, seed: 4);
      final deals = [for (var n = 0; n < 4000; n++) dealer.deal(n)];
      final held = deals.where((d) => d.hand & favoured != 0).length / 4000;
      var missed = 1.0;
      for (var left = 40; left > 30; left--) {
        missed *= left / (left + 4);
      }
      expect(held, closeTo(1 - missed, 0.03));
    });

    test('deal n is the same asked alone, first or last', () {
      final s = newGame(3);
      final seen = SeatKnowledge.of(viewFor(s, s.turn));
      final net = randomNet(dealInputs, dealOutputs, 5);
      ViewDealer dealer() => ViewDealer(seen, net, seed: 6);
      List<int> cards(ImaginedDeal deal) => [deal.hand, ...deal.stock];

      final upwards = dealer();
      final up = [for (var n = 0; n < 6; n++) cards(upwards.deal(n))];
      final downwards = dealer();
      for (var n = 5; n >= 0; n--) {
        expect(cards(downwards.deal(n)), up[n], reason: 'last to first, $n');
        expect(cards(dealer().deal(n)), up[n], reason: 'alone, $n');
      }
      expect({for (final deal in up) '$deal'}, hasLength(6));
    });

    test('runs the network once for the first card of all its deals', () {
      final s = newGame(3);
      final seen = SeatKnowledge.of(viewFor(s, s.turn));
      final net = _CountingNet(
        randomNet(dealInputs, dealOutputs, 5).toLayers(),
      );
      final dealer = ViewDealer(seen, net, seed: 7);
      for (var n = 1; n <= 5; n++) {
        dealer.deal(n);
        expect(net.starts, 1, reason: 'deal $n');
        expect(net.firstCards, 1, reason: 'deal $n');
        expect(net.laterCards, n * (seen.missing - 1), reason: 'deal $n');
      }
    });

    test('the scores after each card are those of the whole network', () {
      final s = newGame(3);
      final seen = SeatKnowledge.of(viewFor(s, s.turn));
      final plain = _deepDealing();
      final net = _RecordingNet(plain.toLayers());
      final dealer = ViewDealer(seen, net, seed: 9);
      final hands = [for (var n = 0; n < 5; n++) dealer.deal(n).hand];
      // Once for the first card of all deals, then for each later card.
      expect(net.asked, hasLength(1 + 5 * (seen.missing - 1)));
      for (final (i, (:dealt, :scores)) in net.asked.indexed) {
        final cards = bitsToCards(dealt).length;
        expect(cards, i == 0 ? 0 : (i - 1) % (seen.missing - 1) + 1);
        if (i > 0) expect(hands[(i - 1) ~/ (seen.missing - 1)] & dealt, dealt);
        final x = Float64List(dealInputs)..setAll(0, guessFeatures(seen));
        DealInput.dealt.setCards(x, dealt);
        x[DealInput.left.start] = (seen.missing - cards) / 10;
        expect(scores, [
          for (final score in plain.forward(x)) closeTo(score, 1e-4),
        ], reason: 'request $i, $cards cards dealt');
      }
    });

    test('makes no deals from a view whose unseen cards do not add up', () {
      final view = PlayerView(
        seat: 0,
        hand: knockView.hand,
        discardPile: knockView.discardPile,
        stockCount: 29,
        history: knockView.history,
        scores: knockView.scores,
        phase: knockView.phase,
        handNo: 1,
        takenThisTurn: null,
      );
      expect(
        () => ViewDealer(
          SeatKnowledge.of(view),
          randomNet(dealInputs, dealOutputs, 5),
          seed: 1,
        ),
        throwsStateError,
      );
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

    test('mega compares up to 8 moves of at least 0.1%, on 120 to 1920 '
        'deals', () {
      final net = fixedNet(netInputs, netOutputs, {
        for (final (i, card) in knockView.hand.indexed)
          NetOutput.discard.start + bit(card).bitLength - 1: i / 10,
        // About 0.4% and 0.03% of the others' chances together.
        NetOutput.discard.start + idx('A♠'): -4,
        NetOutput.discard.start + idx('2♠'): -7,
      });
      NetSearchPlayer mega(NetWeights net) => NetSearchPlayer.mega(
        net: net,
        dealing: dealing,
        seed: 8,
      );
      final p = mega(net);
      expect((p.deals, p.mostDeals, p.margin), (120, 1920, 2));
      expect(p.table, same(WinChances.neural));
      final legal = knockLegal.whereType<Discard>().toList();
      expect(p.compared(knockView, legal), [
        for (final card in knockView.hand.reversed.take(8)) Discard(card),
      ]);
      final three = [Discard(c('K♣')), Discard(c('A♠')), Discard(c('2♠'))];
      expect(p.compared(knockView, three), three.take(2));
    });

    test('playouts plays the moves out that net picks', () async {
      final net = randomNet(netInputs, netOutputs, 2);
      final other = randomNet(netInputs, netOutputs, 3);
      Future<LookAhead> look(NetWeights net, NetWeights? playouts) =>
          NetSearchPlayer(
            net: net,
            playouts: playouts,
            dealing: dealing,
            seed: 8,
            deals: 6,
            mostDeals: 12,
          ).lookAhead(knockView, knockLegal);
      final own = await look(net, null);
      final same = await look(net, net);
      expect(same.move, own.move);
      expect(same.winChances, own.winChances);
      final mixed = await look(net, other);
      expect(mixed.winChances.keys, own.winChances.keys);
      expect(mixed.winChances, isNot(own.winChances));
    });

    group('with a given work', () {
      // [best] is worth most; the lead changes from deal to deal, so that a
      // huge margin keeps every move in the race.
      List<List<int>> results(DealsPart part, Action best) => [
        for (final move in part.moves)
          [
            for (var n = part.from; n < part.from + part.count; n++)
              move == best ? 60000 + (n.isEven ? 1000 : -1000) : 40000,
          ],
      ];

      test('it is asked for every deal, in parts that follow each other, and '
          'its results decide the move', () async {
        final net = randomNet(netInputs, netOutputs, 2);
        final moves = player(net).compared(knockView, knockLegal);
        expect(moves, hasLength(greaterThan(2)));
        // Whichever move is worth most is played, also the network's last one.
        for (final best in moves) {
          final parts = <DealsPart>[];
          final look = await NetSearchPlayer(
            net: net,
            dealing: dealing,
            seed: 8,
            deals: 4,
            mostDeals: 13,
            margin: 1e9,
            work: (part) {
              parts.add(part);
              return results(part, best);
            },
          ).lookAhead(knockView, knockLegal);
          expect(
            [for (final p in parts) (p.from, p.count)],
            [(0, 4), (4, 4), (8, 5)],
          );
          for (final part in parts) {
            expect(part.moves, moves);
            expect(part.legal, knockLegal);
            expect(part.seen.view, same(knockView));
          }
          expect(look.move, best);
          expect(look.winChances.keys, moves);
          for (final m in moves) {
            // Of 13 deals one more is worth 1,000 steps more than less.
            final chance = m == best ? .6 + .01 / 13 : .4;
            expect(look.winChances[m], closeTo(chance, 1e-9));
          }
        }
      });

      test('it works in other isolates too', () async {
        final look = await NetSearchPlayer(
          net: randomNet(netInputs, netOutputs, 2),
          dealing: dealing,
          seed: 8,
          cores: 3,
          work: _knocksWin,
        ).lookAhead(knockView, knockLegal);
        expect(look.move, isA<Knock>());
        expect(look.winChances.keys.whereType<Discard>(), isNotEmpty);
        look.winChances.forEach((move, chance) {
          expect(chance, move is Knock ? 1 : 0, reason: move.id);
        });
      });

      test('mega takes it too', () async {
        var deals = 0;
        final p = NetSearchPlayer.mega(
          net: randomNet(netInputs, netOutputs, 2),
          dealing: dealing,
          seed: 8,
          work: (part) {
            deals += part.count;
            return _knocksWin(part);
          },
        );
        await p.lookAhead(knockView, [Discard(c('K♣')), Knock(c('K♣'))]);
        expect(deals, 120);
      });
    });

    test('the seed of the deals comes from the hand and the move in it', () {
      expect(NetSearchPlayer.dealSeed(8, knockView), 8 * 100003 + 1009 + 3);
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
        ...neverEnds.toLayers().single.b.asMap(),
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
        ...neverEnds.toLayers().single.b.asMap(),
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

    test('looking ahead gives the chance to win after each compared move, '
        'the most for its own move', () async {
      // After a discard its playouts are draws; the knock wins the game.
      final sure = player(
        fixedNet(netInputs, netOutputs, {
          ...neverEnds.toLayers().single.b.asMap(),
          discardK: 50,
          NetOutput.knock.start + idx('K♣'): -49,
        }),
      );
      final knock = await sure.lookAhead(knockView, knockLegal);
      expect(knock.move, Knock(c('K♣')));
      expect(knock.winChances.keys, sure.compared(knockView, knockLegal));
      expect(knock.winChances[Knock(c('K♣'))], 1);
      expect(knock.winChances[Discard(c('K♣'))], inExclusiveRange(0, 1));

      final net = randomNet(netInputs, netOutputs, 2);
      final positions = <(PlayerView, List<Action>)>[];
      await playGame(
        [CarefulPlayer(), CarefulPlayer()],
        3,
        maxHands: 1,
        onDecision: (s, seat, legal, _) =>
            positions.add((viewFor(s, seat), legal)),
      );
      var seen = 0;
      for (var i = 0; i < positions.length; i += 4) {
        final (view, legal) = positions[i];
        // A small margin: moves drop out after different numbers of deals.
        final p = player(net, deals: 4, mostDeals: 16, margin: 0.3);
        final look = await p.lookAhead(view, legal);
        expect((await p.decide(view, legal)).action, look.move);
        final chances = look.winChances;
        if (chances.isEmpty) continue;
        seen++;
        expect(chances.keys, p.compared(view, legal));
        expect(chances.values, everyElement(inInclusiveRange(0, 1)));
        expect(chances[look.move], chances.values.reduce(max));
      }
      expect(seen, greaterThan(2));
    });

    test('1 and 3 cores give the same move and the same chances', () async {
      final net = randomNet(netInputs, netOutputs, 2);
      // A huge margin plays every round: 4, 4, 8 and 16 deals.
      for (final margin in [0.3, 1e9]) {
        final [one, three] = [
          for (final cores in [1, 3])
            await player(
              net,
              deals: 4,
              mostDeals: 32,
              margin: margin,
              cores: cores,
            ).lookAhead(knockView, knockLegal),
        ];
        expect(three.move, one.move);
        expect(three.winChances, one.winChances);
        expect(one.winChances, hasLength(greaterThan(1)));
      }
    });

    test('a search that could be stopped, but is not, finds the same', () async {
      final p = player(randomNet(netInputs, netOutputs, 2), margin: 1e9);
      final plain = await p.lookAhead(knockView, knockLegal);
      final look = await p.lookAhead(
        knockView,
        knockLegal,
        stop: Completer<void>().future,
      );
      expect(look.move, plain.move);
      expect(look.winChances, plain.winChances);
    });

    test('an error in a worker reaches the caller', () async {
      // Without a score for most cards, it can't deal.
      final broken = NetSearchPlayer(
        net: randomNet(netInputs, netOutputs, 2),
        dealing: randomNet(dealInputs, 2, 6),
        seed: 8,
        cores: 3,
      );
      await expectLater(
        broken
            .lookAhead(knockView, knockLegal)
            .timeout(const Duration(seconds: 20)),
        throwsRangeError,
      );
    });

    group('no worker goes on', () {
      late ReceivePort port;
      late StreamIterator<Object?> told;
      setUp(() {
        _Watched.told = true;
        port = ReceivePort();
        told = StreamIterator(port.timeout(const Duration(seconds: 20)));
      });
      tearDown(() => port.close());

      Future<List<Object?>> next(int count) async => [
        for (var i = 0; i < count; i++)
          if (await told.moveNext()) told.current,
      ];

      test('after a decision of several rounds', () async {
        final (view, legal) = _drawPosition();
        final look = await player(
          randomNet(netInputs, netOutputs, 2),
          deals: 60,
          mostDeals: 240,
          margin: 1e9,
          cores: 3,
        ).lookAhead(view, _Watched(legal, port.sendPort));
        expect(look.winChances, hasLength(2));
        // Three workers for all the rounds, and each of them ends.
        final all = await next(6);
        expect(all.where((what) => what == 'works'), hasLength(3));
        expect(all.where((what) => what == 'gone'), hasLength(3));
      });

      for (final cores in [1, 3]) {
        test('after the search was stopped, on $cores cores', () async {
          final stop = Completer<void>();
          final (view, legal) = _drawPosition();
          final look = player(
            randomNet(netInputs, netOutputs, 2),
            deals: 60,
            mostDeals: 1 << 40,
            margin: 1e9,
            cores: cores,
          ).lookAhead(view, _Watched(legal, port.sendPort), stop: stop.future);
          final stopped = expectLater(
            look.timeout(const Duration(seconds: 20)),
            throwsA(isA<SearchStopped>()),
          );
          expect(await next(cores), everyElement('works'));
          stop.complete();
          await stopped;
          expect(await next(cores), everyElement('gone'));
        });
      }

      test('after the isolate that started it was killed', () async {
        final deciding = await Isolate.spawn(
          _decideForEver,
          _Watched(_drawPosition().$2, port.sendPort),
        );
        expect(await next(3), everyElement('works'));
        deciding.kill(priority: Isolate.immediate);
        expect(await next(3), everyElement('gone'));
      });
    });

    test('looking ahead gives no chances when there is nothing to compare',
        () async {
      final p = player(neverEnds);
      final gin = Gin(c('K♣'));
      final sure = await p.lookAhead(knockView, [Discard(c('K♣')), gin]);
      expect(sure.move, gin);
      expect(sure.winChances, isEmpty);
      final only = await p.lookAhead(knockView, [const DrawStock()]);
      expect(only.move, const DrawStock());
      expect(only.winChances, isEmpty);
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
