import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'bots/net_layout.dart';

/// The layers of a network written by train/net/train_net.py, with ReLU
/// between layers.
final class NetWeights {
  /// Takes each layer's weights out × in by rows, as the files have them.
  NetWeights(List<({Float64List w, Float64List b})> layers)
    : layers = [
        for (final (:w, :b) in layers) (w: _byInput(w, b.length), b: b),
      ];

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

  /// Each layer's weights in × out: all of an input's weights together, so
  /// that [forward] never reads those of an input that is 0. Single precision,
  /// as trained: half the memory, which is what holds several cores back.
  final List<({Float32List w, Float64List b})> layers;

  static Float32List _byInput(Float64List w, int outs) {
    final ins = w.length ~/ outs;
    final turned = Float32List(w.length);
    for (var o = 0; o < outs; o++) {
      for (var k = 0; k < ins; k++) {
        turned[k * outs + o] = w[o * ins + k];
      }
    }
    return turned;
  }

  /// The outputs for [input]: each layer's weights times its input plus its
  /// biases, through a ReLU except after the last layer.
  Float64List forward(Float64List input) {
    var x = input;
    // A plain loop: unpacking `layers.indexed` in a pattern made the compiled
    // code five times slower.
    for (var i = 0; i < layers.length; i++) {
      final w = layers[i].w;
      final y = Float64List.fromList(layers[i].b);
      final outs = y.length;
      for (var k = 0; k < x.length; k++) {
        final value = x[k];
        // Most inputs are 0 and add nothing.
        if (value == 0) continue;
        final from = k * outs;
        for (var o = 0; o < outs; o++) {
          y[o] += w[from + o] * value;
        }
      }
      if (i < layers.length - 1) {
        for (var o = 0; o < outs; o++) {
          y[o] = max(y[o], 0);
        }
      }
      x = y;
    }
    return x;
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
