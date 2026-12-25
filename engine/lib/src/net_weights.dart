import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'bots/net_layout.dart';

/// The layers of a network written by train/net/train_net.py, with ReLU
/// between layers.
base class NetWeights {
  /// Takes each layer's weights out × in by rows, as the files have them. They
  /// are kept in single precision, as trained.
  NetWeights(List<({Float64List w, Float64List b})> layers)
    : _layers = [for (final (:w, :b) in layers) _stored(w, b)];

  /// The weights at [path] as [NetWeights.load] reads them, loaded once per
  /// isolate and kept for its lifetime, as a run of games needs.
  factory NetWeights.shared(
    String path, {
    int inputs = netInputs,
    int outputs = netOutputs,
  }) => _shared.putIfAbsent((
    path,
    inputs,
    outputs,
  ), () => NetWeights.load(path, inputs: inputs, outputs: outputs));

  static final _shared = <(String, int, int), NetWeights>{};

  /// Reads the file at [path], a network from [inputs] to [outputs] numbers:
  /// the format of [NetWeights.fromBytes] if it starts with `GNN1`, otherwise
  /// JSON, `{"layers": [{"w": [[…]], "b": […]}]}`.
  ///
  /// Throws an [ArgumentError] that names [path] if the file can't be read,
  /// is in neither format, or its layer sizes do not fit each other, [inputs]
  /// or [outputs].
  factory NetWeights.load(
    String path, {
    int inputs = netInputs,
    int outputs = netOutputs,
  }) {
    Never refuse(String why) => throw ArgumentError.value(
      path,
      'path',
      'not the weights of a network from $inputs to $outputs numbers: $why',
    );
    final Uint8List bytes;
    try {
      bytes = File(path).readAsBytesSync();
    } on FileSystemException catch (e) {
      refuse(e.osError?.message ?? e.message);
    }
    if (_isBinary(bytes)) {
      try {
        return NetWeights.fromBytes(bytes, inputs: inputs, outputs: outputs);
      } on FormatException catch (e) {
        refuse(e.message);
      }
    }
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException catch (e) {
      refuse('not JSON (${e.message})');
    }
    if (json case {'layers': final List<Object?> list} when list.isNotEmpty) {
      final read = <({Float64List w, Float64List b})>[];
      var ins = inputs;
      for (final (n, layer) in list.indexed) {
        final (w, b) =
            _layer(layer, ins) ??
            refuse('layer ${n + 1} is not rows of $ins numbers, one per bias');
        read.add((w: w, b: b));
        ins = b.length;
      }
      if (ins != outputs) refuse('the last layer has $ins outputs');
      return NetWeights(read);
    }
    refuse('no list of layers');
  }

  /// Reads the binary `GNN1` format, little-endian: the 4 ASCII bytes
  /// `GNN1`, a uint32 layer count, then per layer uint32 `outs`, uint32
  /// `ins`, `outs × ins` float32 weights by rows and `outs` float32 biases.
  ///
  /// Throws a [FormatException] on a wrong magic, a wrong length, or layer
  /// sizes that do not chain from [inputs] to [outputs].
  factory NetWeights.fromBytes(
    Uint8List bytes, {
    int inputs = netInputs,
    int outputs = netOutputs,
  }) {
    final data = ByteData.sublistView(bytes);
    var at = 0;
    int u32() {
      if (at + 4 > data.lengthInBytes) {
        throw const FormatException('Net weights end too early');
      }
      final v = data.getUint32(at, Endian.little);
      at += 4;
      return v;
    }

    Float64List floats(int n) {
      if (n > (data.lengthInBytes - at) ~/ 4) {
        throw const FormatException('Net weights end too early');
      }
      final out = Float64List(n);
      for (var i = 0; i < n; i++, at += 4) {
        out[i] = data.getFloat32(at, Endian.little);
      }
      return out;
    }

    if (!_isBinary(bytes)) {
      throw const FormatException('Net weights do not start with GNN1');
    }
    at = 4;
    final count = u32();
    if (count == 0) throw const FormatException('Net weights have no layers');
    final layers = <({Float64List w, Float64List b})>[];
    var expected = inputs;
    for (var i = 0; i < count; i++) {
      final outs = u32();
      final ins = u32();
      if (ins != expected) {
        throw FormatException('Layer $i takes $ins inputs, not $expected');
      }
      if (outs == 0) throw FormatException('Layer $i has no outputs');
      layers.add((w: floats(outs * ins), b: floats(outs)));
      expected = outs;
    }
    if (expected != outputs) {
      throw FormatException('Net weights give $expected outputs, not $outputs');
    }
    if (at != data.lengthInBytes) {
      throw FormatException(
        'Net weights have ${data.lengthInBytes - at} bytes left over',
      );
    }
    return NetWeights(layers);
  }

  static bool _isBinary(Uint8List bytes) =>
      bytes.length >= 4 && String.fromCharCodes(bytes, 0, 4) == 'GNN1';

  /// The layers as [forward] calculates with them, two outputs at a time. `w`
  /// has the weights in × out: all of an input's weights together, so that
  /// those of an input that is 0 are never read. Each input's weights and the
  /// biases `b` are padded with a 0 to an even number of outputs; `outs` is the
  /// number without it.
  final List<({Float64x2List w, Float64List b, int outs})> _layers;

  static ({Float64x2List w, Float64List b, int outs}) _stored(
    Float64List w,
    Float64List b,
  ) {
    final outs = b.length;
    final ins = w.length ~/ outs;
    final padded = outs + outs % 2;
    final stored = Float64x2List(ins * padded ~/ 2);
    final numbers = stored.buffer.asFloat64List();
    final single = Float32List(1);
    for (var o = 0; o < outs; o++) {
      for (var k = 0; k < ins; k++) {
        single[0] = w[o * ins + k];
        numbers[k * padded + o] = single[0];
      }
    }
    return (w: stored, b: Float64List(padded)..setAll(0, b), outs: outs);
  }

  /// The layers as the constructor takes them, copied.
  List<({Float64List w, Float64List b})> toLayers() => [
    for (final (:w, :b, :outs) in _layers)
      (
        w: _byOutput(w.buffer.asFloat64List(), b.length, outs),
        b: b.sublist(0, outs),
      ),
  ];

  static Float64List _byOutput(Float64List numbers, int padded, int outs) {
    final ins = numbers.length ~/ padded;
    final w = Float64List(ins * outs);
    for (var o = 0; o < outs; o++) {
      for (var k = 0; k < ins; k++) {
        w[o * ins + k] = numbers[k * padded + o];
      }
    }
    return w;
  }

  /// The outputs for [input]: each layer's weights times its input plus its
  /// biases, through a ReLU except after the last layer.
  Float64List forward(Float64List input) {
    var x = input;
    var ins = input.length;
    // A plain loop: unpacking `_layers.indexed` in a pattern made the compiled
    // code five times slower.
    for (var i = 0; i < _layers.length; i++) {
      final layer = _layers[i];
      final y = Float64List.fromList(layer.b);
      _addInputs(y, layer.w, x, ins);
      ins = layer.outs;
      if (i < _layers.length - 1) {
        for (var o = 0; o < ins; o++) {
          y[o] = max(y[o], 0);
        }
      }
      x = y;
    }
    return x.length == ins ? x : x.sublist(0, ins);
  }

  /// Adds to the outputs [y] the weights [w] times the first [ins] numbers of
  /// [x]. The products are added one after the other in the order of the
  /// inputs: any other order rounds differently.
  static void _addInputs(
    Float64List y,
    Float64x2List w,
    Float64List x,
    int ins,
  ) {
    final pairs = y.length ~/ 2;
    final sums = y.buffer.asFloat64x2List();
    // Most inputs are 0 and add nothing.
    final used = Int32List(ins);
    var count = 0;
    for (var k = 0; k < ins; k++) {
      if (x[k] != 0) used[count++] = k;
    }
    var n = 0;
    // Four inputs per pass over the outputs read and write these less often.
    for (; n + 4 <= count; n += 4) {
      final a = used[n], b = used[n + 1], c = used[n + 2], d = used[n + 3];
      final xa = Float64x2.splat(x[a]), xb = Float64x2.splat(x[b]);
      final xc = Float64x2.splat(x[c]), xd = Float64x2.splat(x[d]);
      final fromA = a * pairs, fromB = b * pairs;
      final fromC = c * pairs, fromD = d * pairs;
      for (var o = 0; o < pairs; o++) {
        sums[o] =
            sums[o] +
            w[fromA + o] * xa +
            w[fromB + o] * xb +
            w[fromC + o] * xc +
            w[fromD + o] * xd;
      }
    }
    for (; n < count; n++) {
      final xa = Float64x2.splat(x[used[n]]);
      final from = used[n] * pairs;
      for (var o = 0; o < pairs; o++) {
        sums[o] = sums[o] + w[from + o] * xa;
      }
    }
  }
}

/// The weights and biases of [layer], a layer with [ins] inputs: as many
/// rows of [ins] numbers as biases. Null if it is not.
(Float64List, Float64List)? _layer(Object? layer, int ins) {
  if (layer case {'w': final List<Object?> rows, 'b': final List<Object?> b}
      when rows.isNotEmpty && rows.length == b.length) {
    final w = Float64List(rows.length * ins);
    for (final (o, row) in rows.indexed) {
      if (row is! List<Object?> || row.length != ins) return null;
      for (final (k, v) in row.indexed) {
        if (v is! num) return null;
        w[o * ins + k] = v.toDouble();
      }
    }
    if (b.any((v) => v is! num)) return null;
    return (
      w,
      Float64List.fromList([for (final v in b) (v! as num).toDouble()]),
    );
  }
  return null;
}
