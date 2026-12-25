import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import 'look_ahead/net_files.dart';
import 'look_ahead/nets.dart';

Card c(String text) => Card.parse(text);
List<Card> cards(String texts) => [for (final t in texts.split(' ')) c(t)];

/// The card's place in a block of 52 inputs (bits of `fast_hand.dart`).
int idx(Card card) => card.suit.index * 13 + card.rank - 1;

/// The 52 inputs from [start] on, as a map from card to value, zeros left out.
Map<Card, double> block(List<double> x, int start) => {
  for (final card in fullDeck())
    if (x[start + idx(card)] != 0) card: x[start + idx(card)],
};

Map<Card, double> ones(String texts) => {
  for (final card in cards(texts)) card: 1,
};

// Dealer 0: seat 1 decides on the upcard J♦ first. Seat 1 is the opponent.
final history = <({int seat, Action action})>[
  (seat: 1, action: const PassUpcard()),
  (seat: 0, action: const PassUpcard()),
  (seat: 1, action: const DrawStock()), // nothing on offer: refuses no card
  (seat: 1, action: Discard(c('8♣'))),
  (seat: 0, action: const DrawStock()),
  (seat: 0, action: Discard(c('6♥'))),
  (seat: 1, action: TakeDiscard(c('6♥'))), // it must hold 6♥
  (seat: 1, action: Discard(c('7♣'))),
  (seat: 0, action: const DrawStock()),
  (seat: 0, action: Discard(c('2♦'))),
  (seat: 1, action: const DrawStock()), // refuses 2♦
  (seat: 1, action: Discard(c('J♣'))),
];

const handText = 'A♠ 2♠ 3♠ 7♥ 7♦ 9♣ K♥ 4♦ 5♣ Q♠';

/// Seat 0 to draw, J♣ on top of the pile.
PlayerView drawView() => PlayerView(
  seat: 0,
  hand: cards(handText),
  discardPile: cards('J♦ 8♣ 7♣ 2♦ J♣'),
  stockCount: 27,
  history: history,
  scores: [20, 45],
  phase: Phase.draw,
  handNo: 1,
  takenThisTurn: null,
);

/// Seat 0 has taken J♣ and must discard.
PlayerView discardView() => PlayerView(
  seat: 0,
  hand: cards('$handText J♣'),
  discardPile: cards('J♦ 8♣ 7♣ 2♦'),
  stockCount: 27,
  history: [...history, (seat: 0, action: TakeDiscard(c('J♣')))],
  scores: [20, 45],
  phase: Phase.discard,
  handNo: 1,
  takenThisTurn: c('J♣'),
);

final drawLegal = [const DrawStock(), TakeDiscard(c('J♣'))];
final discardLegal = [for (final card in cards(handText)) Discard(card)];

/// Every legal move of every kind, with the output it should have.
final everyAction = <(Action, int)>[
  (const DrawStock(), 0),
  (const PassUpcard(), 1),
  (TakeDiscard(c('A♣')), 2),
  (TakeUpcard(c('K♠')), 2),
  for (final card in fullDeck()) ...[
    (Discard(card), 3 + idx(card)),
    (Knock(card), 55 + idx(card)),
    (Gin(card), 107 + idx(card)),
  ],
  (const BigGin(), 159),
];

/// The bytes of a network in the `GNN1` format: [layers] as (outs, ins,
/// weights by rows, biases); another [magic] or [extra] bytes break it.
Uint8List gnn(
  List<({int outs, int ins, List<double> w, List<double> b})> layers, {
  String magic = 'GNN1',
  int extra = 0,
}) {
  final out = BytesBuilder();
  final word = ByteData(4);
  void u32(int v) {
    word.setUint32(0, v, Endian.little);
    out.add(word.buffer.asUint8List(0, 4));
  }

  void f32(double v) {
    word.setFloat32(0, v, Endian.little);
    out.add(word.buffer.asUint8List(0, 4));
  }

  out.add(magic.codeUnits);
  u32(layers.length);
  for (final l in layers) {
    u32(l.outs);
    u32(l.ins);
    l.w.forEach(f32);
    l.b.forEach(f32);
  }
  out.add(Uint8List(extra));
  return out.toBytes();
}

/// [n] values from [random], exact in float32.
List<double> values(Random random, int n) => [
  for (var i = 0; i < n; i++) (random.nextInt(17) - 8) / 8,
];

({int outs, int ins, List<double> w, List<double> b}) layer(
  Random random,
  int outs,
  int ins,
) => (
  outs: outs,
  ins: ins,
  w: values(random, outs * ins),
  b: values(random, outs),
);

/// Random layers of these [sizes], from the inputs to the outputs, with weights
/// as the constructor of [NetWeights] takes them.
List<({Float64List w, Float64List b})> randomLayers(
  Random random,
  List<int> sizes,
) {
  Float64List values(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) random.nextDouble() * 2 - 1,
  ]);
  return [
    for (var i = 1; i < sizes.length; i++)
      (w: values(sizes[i - 1] * sizes[i]), b: values(sizes[i])),
  ];
}

/// What a network of [layers] gives for [input], one number at a time and in
/// double precision.
List<double> plainForward(
  List<({Float64List w, Float64List b})> layers,
  List<double> input,
) {
  var x = input;
  for (final (i, layer) in layers.indexed) {
    final w = layer.w;
    x = [
      for (var o = 0; o < layer.b.length; o++)
        [
          for (var k = 0; k < x.length; k++) w[o * x.length + k] * x[k],
        ].fold(layer.b[o], (sum, part) => sum + part),
    ];
    if (i < layers.length - 1) x = [for (final v in x) v < 0 ? 0 : v];
  }
  return x;
}

/// [numbers], each up to the rounding of a small network in single precision.
List<Matcher> near(List<double> numbers) => [
  for (final n in numbers) closeTo(n, 1e-4),
];

void main() {
  late Directory dir;
  setUpAll(() => dir = Directory.systemTemp.createTempSync('net_player'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  var files = 0;
  String write(Object json) {
    final file = File('${dir.path}/${files++}.json')
      ..writeAsStringSync(jsonEncode(json));
    return file.path;
  }

  /// One layer, netInputs → netOutputs, all weights 0: the outputs are [b].
  String biasOnly(Map<int, double> scores) => write({
    'layers': [
      {
        'w': List.filled(netOutputs, List.filled(netInputs, 0)),
        'b': [for (var o = 0; o < netOutputs; o++) scores[o] ?? 0],
      },
    ],
  });

  group('netFeatures', () {
    test('returns exactly netInputs numbers', () {
      expect(netFeatures(drawView(), drawLegal), hasLength(netInputs));
      expect(netFeatures(discardView(), discardLegal), hasLength(netInputs));
      expect(netInputs, 52 * 8 + 3 + 4 + 5 + 52 + netOutputs);
    });

    test('the six blocks of 52 cards', () {
      final x = netFeatures(drawView(), drawLegal);
      expect(block(x, 0), ones(handText));
      expect(block(x, 52), ones('J♦ 8♣ 7♣ 2♦ J♣'));
      expect(block(x, 104), ones('J♣'));
      expect(block(x, 156), ones('6♥'));
      expect(block(x, 208), ones('8♣ 7♣ J♣'));
      expect(block(x, 260), isEmpty);

      final y = netFeatures(discardView(), discardLegal);
      expect(block(y, 0), ones('$handText J♣'));
      expect(block(y, 104), ones('2♦'));
      expect(block(y, 260), ones('J♣'));
    });

    test('an empty discard pile has no top card', () {
      final view = PlayerView(
        seat: 1,
        hand: cards(handText),
        discardPile: const [],
        stockCount: 0,
        history: const [],
        scores: const [0, 0],
        phase: Phase.draw,
        handNo: 1,
        takenThisTurn: null,
      );
      final x = netFeatures(view, const [DrawStock()]);
      expect(block(x, 52), isEmpty);
      expect(block(x, 104), isEmpty);
      expect(x.sublist(425, 427), [0, 0]);
    });

    test('the phase, the scores, the stock and the cards thrown, scaled', () {
      final x = netFeatures(drawView(), drawLegal);
      expect(x.sublist(312, 319), [0, 1, 0, 0.20, 0.45, 27 / 31, 5 / 30]);
      final y = netFeatures(discardView(), discardLegal);
      expect(y.sublist(312, 315), [0, 0, 1]);

      final upcard = PlayerView(
        seat: 1,
        hand: cards(handText),
        discardPile: cards('J♦'),
        stockCount: 31,
        history: const [],
        scores: const [70, 10],
        phase: Phase.upcard,
        handNo: 3,
        takenThisTurn: null,
      );
      final z = netFeatures(upcard, [TakeUpcard(c('J♦')), const PassUpcard()]);
      // Seat 1: its own score first.
      expect(z.sublist(312, 319), [1, 0, 0, 0.10, 0.70, 1, 0]);
    });

    test('the deadwood without each hand card', () {
      // A♠ 2♠ 3♠ is a run, 52 points of deadwood are left.
      final x = netFeatures(drawView(), drawLegal);
      final expected = {
        'A♠': 57, '2♠': 56, '3♠': 55, '7♥': 45, '7♦': 45, //
        '9♣': 43, 'K♥': 42, '4♦': 48, '5♣': 47, 'Q♠': 42,
      };
      expect(block(x, 319), {
        for (final MapEntry(:key, :value) in expected.entries)
          c(key): value / 100,
      });
    });

    test('the unseen cards that would join a meld, not those in the pile', () {
      // 4♠ extends the run, 7♠ and 7♣ make a set of sevens; 7♣ is in the pile.
      final x = netFeatures(drawView(), drawLegal);
      expect(block(x, 371), ones('4♠ 7♠'));
    });

    test('the five numbers after them, before the draw', () {
      final x = netFeatures(drawView(), drawLegal);
      expect(x.sublist(423, 428), [
        0.52, // deadwood now
        0, // no throw to make with 10 cards
        0.52, // after taking J♣ and throwing a ten-point card
        0, // J♣ joins no meld
        2 / 20, // 4♠ and 7♠
      ]);
    });

    test('the five numbers after them, with 11 cards', () {
      final y = netFeatures(discardView(), discardLegal);
      // 62 points with J♣; throwing a ten-point card leaves 52. After the
      // draw nothing is said of the pile's top. 10♣ now joins 9♣ and J♣.
      expect(y.sublist(423, 428), [0.62, 0.52, 0, 0, 3 / 20]);
      expect(block(y, 371), ones('4♠ 7♠ 10♣'));
    });

    test('a top card that would join a meld', () {
      final view = PlayerView(
        seat: 0,
        hand: cards(handText),
        discardPile: cards('J♦ 4♠'),
        stockCount: 30,
        history: const [],
        scores: const [0, 0],
        phase: Phase.draw,
        handNo: 1,
        takenThisTurn: null,
      );
      final x = netFeatures(view, [const DrawStock(), TakeDiscard(c('4♠'))]);
      // With 4♠ the run is A♠–4♠; throwing K♥ leaves 42.
      expect(x.sublist(425, 427), [0.42, 1]);
      expect(block(x, 371), ones('7♠ 7♣'));
    });

    test('the cards the opponent refused by drawing from the stock', () {
      final x = netFeatures(drawView(), drawLegal);
      expect(block(x, 428), ones('2♦'));
    });

    test("Careful's move, without reading the opponent, as one input", () {
      for (final (view, legal) in [
        (drawView(), drawLegal),
        (discardView(), discardLegal),
      ]) {
        final x = netFeatures(view, legal);
        final careful = CarefulPlayer(readsOpponent: false)
            .decideNow(view, legal)
            .action;
        final last = x.sublist(480);
        expect(last, hasLength(netOutputs));
        expect(last[netActionIndex(careful)], 1);
        expect(last.where((v) => v != 0), [1]);
      }
    });
  });

  group('netActionIndex', () {
    test('maps every kind of action to its output', () {
      for (final (action, index) in everyAction) {
        expect(netActionIndex(action), index, reason: action.id);
        expect(index, inInclusiveRange(0, netOutputs - 1));
      }
      expect(everyAction.map((e) => e.$2).toSet(), hasLength(netOutputs));
    });

    test(
      'gives no two legal moves the same output, on 200 positions',
      () async {
        var positions = 0;
        for (var seed = 1; positions < 200; seed++) {
          for (final (_, legal) in await trainingCandidates(seed)) {
            final outputs = legal.map(netActionIndex).toSet();
            expect(outputs, hasLength(legal.length), reason: '$legal');
            positions++;
          }
        }
      },
    );
  });

  group('NetWeights', () {
    // 3 → 2 → 2: hidden h0 = relu(1·x0 − 2·x1 + 0·x2 + 0.5),
    // h1 = relu(0·x0 + 1·x1 + 3·x2 − 1); out = [h0 − h1, 2·h0 + h1 − 1].
    final tiny = {
      'layers': [
        {
          'w': [
            [1, -2, 0],
            [0, 1, 3],
          ],
          'b': [0.5, -1],
        },
        {
          'w': [
            [1, -1],
            [2, 1],
          ],
          'b': [0, -1],
        },
      ],
    };

    test('a hand-made network gives the outputs worked out by hand', () {
      final net = NetWeights.load(write(tiny), inputs: 3, outputs: 2);
      // h = [relu(1 − 4 + 0.5), relu(2 + 3 − 1)] = [0, 4].
      expect(net.forward(Float64List.fromList([1, 2, 1])), [-4, 3]);
      // h = [relu(3 + 0.5), relu(0 − 1)] = [3.5, 0]: no ReLU at the end.
      expect(net.forward(Float64List.fromList([3, 0, 0])), [3.5, 6]);
      // h = [0, 0]: the outputs are the last biases, −1 stays negative.
      expect(net.forward(Float64List.fromList([0, 1, 0])), [0, -1]);
    });

    test('forward gives what a plain loop in double precision gives', () {
      final random = Random(21);
      for (final sizes in [
        [12, 1],
        [12, 6],
        [12, 7],
        [12, 8],
        [12, 8, 4],
        [12, 8, 5],
        [12, 7, 6],
        [12, 9, 11, 3],
        [13, 16, 12, 8],
        [13, 10, 16, 5],
      ]) {
        final layers = randomLayers(random, sizes);
        final net = NetWeights(layers);
        for (var used = 0; used <= 9; used++) {
          final input = Float64List(sizes.first);
          final places = [for (var k = 0; k < input.length; k++) k]
            ..shuffle(random);
          for (final k in places.take(used)) {
            input[k] = random.nextDouble() * 4 - 2;
          }
          expect(
            net.forward(input),
            near(plainForward(layers, input)),
            reason: '$sizes, $used inputs that are not 0',
          );
        }
      }
    });

    test('an input added to the sums of the first layer counts as if it had '
        'been there', () {
      final random = Random(23);
      for (final sizes in [
        [12, 6],
        [12, 8],
        [12, 8, 5],
        [12, 7, 8],
      ]) {
        final layers = randomLayers(random, sizes);
        final net = NetWeights(layers);
        final input = Float64List(12)
          ..[2] = 0.5
          ..[7] = -1;
        final sums = net.firstSums(input);
        final before = net.forward(input);
        expect(net.forwardFrom(sums), before);

        final added = Float32x4List.fromList(sums);
        net.addInput(added, 4, 1);
        net.addInput(added, 7, 0.25);
        expect(
          net.forwardFrom(added),
          near(
            plainForward(
              layers,
              Float64List.fromList(input)
                ..[4] = 1
                ..[7] = -0.75,
            ),
          ),
          reason: '$sizes',
        );
        // Neither calculating nor adding to the copy changed the sums.
        expect(net.forwardFrom(sums), before);
      }
    });

    test('gives its weights and biases as the numbers it was made of, in single '
        'precision', () {
      final layers = randomLayers(Random(22), [3, 5, 2]);
      final net = NetWeights(layers);
      final read = net.toLayers();
      expect(read, hasLength(2));
      for (final (i, (:w, :b)) in read.indexed) {
        expect(w, Float32List.fromList(layers[i].w));
        expect(b, Float32List.fromList(layers[i].b));
      }
      // A copy: writing to it changes nothing.
      read.first.w[0] = 100;
      expect(net.toLayers().first.w[0], isNot(100));
    });

    test('refuses layers that do not fit, naming the file', () {
      final layer = {
        'w': [
          [1, 2, 3],
          [4, 5, 6],
        ],
        'b': [0, 0],
      };
      for (final (what, json) in [
        (
          'first layer not 3 wide',
          {
            'layers': [
              {
                'w': [
                  [1, 2],
                  [3, 4],
                ],
                'b': [0, 0],
              },
            ],
          },
        ),
        (
          'last layer not 2 high',
          {
            'layers': [
              layer,
              {
                'w': [
                  [1, 2],
                ],
                'b': [0],
              },
            ],
          },
        ),
        (
          'layers that do not fit each other',
          {
            'layers': [layer, layer],
          },
        ),
        (
          'rows of different lengths',
          {
            'layers': [
              {
                'w': [
                  [1, 2, 3],
                  [4, 5],
                ],
                'b': [0, 0],
              },
            ],
          },
        ),
        (
          'biases not one per row',
          {
            'layers': [
              {
                'w': [
                  [1, 2, 3],
                  [4, 5, 6],
                ],
                'b': [0],
              },
            ],
          },
        ),
        ('no layers', {'layers': <Object>[]}),
        ('not weights at all', {'net': 1}),
        (
          'a number that is text',
          {
            'layers': [
              {
                'w': [
                  [1, 2, '3'],
                  [4, 5, 6],
                ],
                'b': [0, 0],
              },
            ],
          },
        ),
      ]) {
        final path = write(json);
        expect(
          () => NetWeights.load(path, inputs: 3, outputs: 2),
          throwsA(
            isA<ArgumentError>().having((e) => '$e', 'text', contains(path)),
          ),
          reason: what,
        );
      }
    });

    test('by default needs netInputs in and netOutputs out', () {
      expect(NetWeights.load(biasOnly({})).forward(Float64List(netInputs)), [
        for (var o = 0; o < netOutputs; o++) 0,
      ]);
      final path = write(tiny);
      expect(
        () => NetWeights.load(path),
        throwsA(
          isA<ArgumentError>().having((e) => '$e', 'text', contains(path)),
        ),
      );
    });

    test('a file that is missing or not JSON is refused, naming it', () {
      final missing = '${dir.path}/missing.json';
      final notJson = File('${dir.path}/not.json')..writeAsStringSync('{"lay');
      for (final path in [missing, notJson.path]) {
        expect(
          () => NetWeights.load(path),
          throwsA(
            isA<ArgumentError>().having((e) => '$e', 'text', contains(path)),
          ),
        );
      }
    });
  });

  group('NetWeights.load by format', () {
    test('a network gives the same outputs from either format', () {
      final path = writeBinaryNet(
        '${dir.path}/same.bin',
        randomNet(guessInputs, guessOutputs, 3),
      );
      NetWeights load(String path) =>
          NetWeights.load(path, inputs: guessInputs, outputs: guessOutputs);
      final binary = load(path);
      final json = load(writeJsonNet('${dir.path}/same.json', binary));
      final input = Float64List.fromList([
        for (var i = 0; i < guessInputs; i++) i % 3 / 2,
      ]);
      final out = binary.forward(input);
      expect(out.toSet(), hasLength(guessOutputs));
      expect(json.forward(input), out);
    });

    test('a binary file that is broken or of other sizes is refused, '
        'naming it', () {
      final whole = gnn([layer(Random(1), netOutputs, netInputs)]);
      for (final (n, bytes) in [
        Uint8List.sublistView(whole, 0, whole.length - 1),
        Uint8List.sublistView(whole, 0, 4),
        gnn([layer(Random(1), netOutputs, netInputs + 1)]),
        gnn([layer(Random(1), 0, netInputs), layer(Random(1), netOutputs, 0)]),
        // Neither format, nor text.
        Uint8List.fromList([255, 254, 0, 1, 2]),
      ].indexed) {
        final path = '${dir.path}/broken$n.bin';
        File(path).writeAsBytesSync(bytes);
        expect(
          () => NetWeights.load(path),
          throwsA(
            isA<ArgumentError>().having((e) => '$e', 'text', contains(path)),
          ),
          reason: '$n',
        );
      }
    });
  });

  group('NetPlayer', () {
    test('plays the legal move with the highest score', () {
      final player = NetPlayer(
        biasOnly({3 + idx(c('9♣')): 2, 3 + idx(c('K♥')): 1.5}),
      );
      expect(
        player.decideNow(discardView(), discardLegal).action,
        Discard(c('9♣')),
      );
    });

    test('ignores higher scores of moves that are not legal', () {
      final player = NetPlayer(
        biasOnly({0: 9, 2: 8, 3 + idx(c('J♣')): 7, 3 + idx(c('K♥')): 1}),
      );
      // Drawing, taking and throwing J♣ are not legal when discarding.
      expect(
        player.decideNow(discardView(), discardLegal).action,
        Discard(c('K♥')),
      );
    });

    test('takes the first legal move on a tie', () {
      final player = NetPlayer(
        biasOnly({3 + idx(c('7♥')): 1, 3 + idx(c('4♦')): 1}),
      );
      expect(
        player.decideNow(discardView(), discardLegal).action,
        Discard(c('7♥')),
      );
      final reversed = discardLegal.reversed.toList();
      expect(
        player.decideNow(discardView(), reversed).action,
        Discard(c('4♦')),
      );
      final allZero = NetPlayer(biasOnly({}));
      expect(allZero.decideNow(drawView(), drawLegal).action, drawLegal.first);
    });

    test('decide gives the same move as decideNow', () async {
      final player = NetPlayer(biasOnly({2: 1}));
      expect(
        (await player.decide(drawView(), drawLegal)).action,
        TakeDiscard(c('J♣')),
      );
      expect(player.name, 'net');
    });

    test('chances are the softmax of the scores of the legal moves only', () {
      // Taking twice as likely as drawing; passing and big gin are not legal.
      final player = NetPlayer(biasOnly({0: 1, 1: 9, 2: 1 + ln2, 159: 9}));
      final chances = player.chances(drawView(), drawLegal);
      expect(chances.keys, ['draw stock', 'take discard J♣']);
      expect(chances['draw stock'], closeTo(1 / 3, 1e-6));
      expect(chances['take discard J♣'], closeTo(2 / 3, 1e-6));
    });

    test('chances cover the legal moves, add up to 1 and are highest for the '
        'move decideNow picks', () {
      final player = NetPlayer('test/net/tiny.json');
      for (final (view, legal) in [
        (drawView(), drawLegal),
        (discardView(), discardLegal),
      ]) {
        final chances = player.chances(view, legal);
        expect(chances.keys, [for (final a in legal) a.id]);
        expect(chances.values.reduce((a, b) => a + b), closeTo(1, 1e-9));
        final best = player.decideNow(view, legal).action;
        expect(chances[best.id], chances.values.reduce(max));
      }
    });

    test('chances stay finite for very large scores', () {
      for (final (draw, take) in [(1e6, 1e6 - 1), (-1e6 + 1, -1e6)]) {
        final chances = NetPlayer(
          biasOnly({0: draw, 2: take}),
        ).chances(drawView(), drawLegal);
        expect(chances['draw stock'], closeTo(1 / (1 + exp(-1)), 1e-9));
        expect(chances['take discard J♣'], closeTo(1 / (1 + e), 1e-9));
      }
      final apart = NetPlayer(
        biasOnly({0: -1e6, 2: 1e6}),
      ).chances(drawView(), drawLegal);
      expect(apart.values, [0, 1]);
    });

    test('two players with the same file share one loaded copy', () {
      final path = biasOnly({});
      expect(
        identical(NetPlayer(path).weights, NetPlayer(path).weights),
        isTrue,
      );
      expect(
        identical(NetPlayer(path).weights, NetPlayer(biasOnly({})).weights),
        isFalse,
      );
    });

    test('plays the same moves as before with weights in the trained '
        "network's format, on 50 of the 200 positions", () async {
      // test/net/tiny.json: 640 → 16 → 16 → 160 in train_net.py's JSON, seeded
      // random weights; tiny_moves.json: the moves the spike's code chose
      // with it, by game seed of positionLine.
      final player = NetPlayer('test/net/tiny.json');
      final expected = (jsonDecode(
        File('test/net/tiny_moves.json').readAsStringSync(),
      ) as Map).cast<String, String>();
      expect(expected, hasLength(200));
      // Every 4th: each position costs a whole game to reach.
      for (final (i, MapEntry(key: seed, value: move))
          in expected.entries.indexed) {
        if (i % 4 != 0) continue;
        final line = await positionLine(int.parse(seed));
        final s = readPositionLine(line, path: 'f', number: 1).state;
        final legal = legalActions(s);
        expect(
          player.decideNow(viewFor(s, s.turn), legal).action.id,
          move,
          reason: 'seed $seed',
        );
      }
    });
  });

  group('botByName', () {
    test('makes a NetPlayer from net:<path>', () {
      final path = biasOnly({});
      expect(isBotName('net:$path'), isTrue);
      expect(
        botByName('net:$path', 1),
        isA<NetPlayer>().having((p) => p.path, 'path', path),
      );
      expect(botNamesHelp, contains('net:<weights.json>'));
    });

    test('a missing or unreadable file is no bot, and the error names it', () {
      final bad = File('${dir.path}/bad.json')..writeAsStringSync('[1, 2]');
      for (final path in ['${dir.path}/missing.json', bad.path, '']) {
        expect(isBotName('net:$path'), isFalse, reason: path);
        expect(
          () => botByName('net:$path', 1),
          throwsA(
            isA<ArgumentError>().having(
              (e) => '$e',
              'text',
              contains('net:$path'),
            ),
          ),
          reason: path,
        );
      }
    });
  });

  group('NetWeights.fromBytes', () {
    // netInputs → 2 hidden (ReLU) → netOutputs, mostly zeros.
    List<double> first() => [
      for (var i = 0; i < 2 * netInputs; i++)
        switch (i) {
          0 => 1,
          1 => -2,
          final i when i == netInputs + 2 => 0.5,
          _ => 0,
        },
    ];
    List<double> second() => [
      for (var i = 0; i < 2 * netOutputs; i++)
        switch (i) {
          0 => 2,
          1 => -1,
          2 => 0.5,
          3 => 1.5,
          _ => 0,
        },
    ];
    List<double> secondBias() => [0, 1, for (var i = 2; i < netOutputs; i++) 0];

    test(
      'reads a small network that gives the forward of the same weights',
      () {
        final built = NetWeights([
          (
            w: Float64List.fromList(first()),
            b: Float64List.fromList([0.5, -0.75]),
          ),
          (
            w: Float64List.fromList(second()),
            b: Float64List.fromList(secondBias()),
          ),
        ]);
        final read = NetWeights.fromBytes(
          gnn([
            (outs: 2, ins: netInputs, w: first(), b: [0.5, -0.75]),
            (outs: netOutputs, ins: 2, w: second(), b: secondBias()),
          ]),
        );
        final input = Float64List(netInputs)
          ..[0] = 1
          ..[1] = 0.5
          ..[2] = 2;
        // Hidden: [1 - 1 + 0.5, 1 - 0.75] = [0.5, 0.25].
        // Out: [1 - 0.25, 0.25 + 0.375 + 1, 0, …].
        final want = [0.75, 1.625, for (var i = 2; i < netOutputs; i++) 0.0];
        expect(built.forward(input), want);
        expect(read.forward(input), want);
      },
    );

    test('throws on a wrong magic', () {
      final random = Random(1);
      expect(
        () => NetWeights.fromBytes(
          gnn([
            layer(random, 4, netInputs),
            layer(random, netOutputs, 4),
          ], magic: 'GNN2'),
        ),
        throwsFormatException,
      );
    });

    test('throws on too few bytes', () {
      final random = Random(2);
      final bytes = gnn([
        layer(random, 4, netInputs),
        layer(random, netOutputs, 4),
      ]);
      for (final length in [bytes.length - 4, 6, 0]) {
        expect(
          () => NetWeights.fromBytes(Uint8List.sublistView(bytes, 0, length)),
          throwsFormatException,
          reason: '$length bytes',
        );
      }
    });

    test('throws on bytes left over', () {
      final random = Random(3);
      expect(
        () => NetWeights.fromBytes(
          gnn([
            layer(random, 4, netInputs),
            layer(random, netOutputs, 4),
          ], extra: 4),
        ),
        throwsFormatException,
      );
    });

    test('throws when the layer sizes do not chain', () {
      final random = Random(4);
      expect(
        () => NetWeights.fromBytes(
          gnn([layer(random, 4, netInputs), layer(random, netOutputs, 3)]),
        ),
        throwsFormatException,
      );
    });

    test('throws when the first ins is not netInputs', () {
      final random = Random(5);
      expect(
        () => NetWeights.fromBytes(
          gnn([layer(random, 4, netInputs - 1), layer(random, netOutputs, 4)]),
        ),
        throwsFormatException,
      );
    });

    test('throws when the last outs is not netOutputs', () {
      final random = Random(6);
      expect(
        () => NetWeights.fromBytes(
          gnn([layer(random, 4, netInputs), layer(random, netOutputs + 1, 4)]),
        ),
        throwsFormatException,
      );
    });

    test('throws on no layers', () {
      expect(() => NetWeights.fromBytes(gnn([])), throwsFormatException);
    });

    test('reads a network of other sizes when given inputs and outputs', () {
      final random = Random(7);
      // The shape of hand-guess.bin: guessInputs → 512 → 512 → guessOutputs.
      final bytes = gnn([
        layer(random, 512, guessInputs),
        layer(random, 512, 512),
        layer(random, guessOutputs, 512),
      ]);
      final read = NetWeights.fromBytes(
        bytes,
        inputs: guessInputs,
        outputs: guessOutputs,
      );
      expect(read.toLayers(), hasLength(3));
      expect(read.forward(Float64List(guessInputs)), hasLength(guessOutputs));
      // The default sizes refuse it.
      expect(() => NetWeights.fromBytes(bytes), throwsFormatException);
    });

    test('refuses wrong sizes against the given inputs and outputs', () {
      final random = Random(8);
      expect(
        () => NetWeights.fromBytes(
          gnn([layer(random, 4, guessInputs - 1), layer(random, 52, 4)]),
          inputs: guessInputs,
          outputs: guessOutputs,
        ),
        throwsFormatException,
      );
      expect(
        () => NetWeights.fromBytes(
          gnn([layer(random, 4, guessInputs), layer(random, 51, 4)]),
          inputs: guessInputs,
          outputs: guessOutputs,
        ),
        throwsFormatException,
      );
    });
  });

  test(
    'NetPlayer.withWeights of the real sizes plays a whole game, all legal',
    () async {
      final random = Random(4);
      final weights = NetWeights.fromBytes(
        gnn([
          layer(random, 512, netInputs),
          layer(random, 512, 512),
          layer(random, netOutputs, 512),
        ]),
      );
      // playGame throws a StateError on an illegal move.
      final record = await playGame([
        NetPlayer.withWeights(weights),
        GreedyPlayer(),
      ], 11);
      expect(record.hands, greaterThan(0));
      expect(record.players[0], 'net');
    },
  );
}
