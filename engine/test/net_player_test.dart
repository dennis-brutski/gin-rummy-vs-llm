import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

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

void main() {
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
  });

  test(
    'NetPlayer.withWeights plays a whole game against Greedy, all legal',
    () async {
      final random = Random(4);
      final weights = NetWeights.fromBytes(
        gnn([
          layer(random, 32, netInputs),
          layer(random, 32, 32),
          layer(random, netOutputs, 32),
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
