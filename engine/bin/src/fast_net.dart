import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

typedef _P = Pointer<Void>;

/// The arithmetic of [NetWeights.forward] in native code (env FASTNET: the library). One per isolate; never freed.
final class FastNet {
  FastNet(NetWeights net, {int inputs = netInputs, int outputs = netOutputs}) {
    final lib = DynamicLibrary.open(Platform.environment['FASTNET']!);
    final layer = lib.lookupFunction<Pointer<Float> Function(_P, Size, Size), Pointer<Float> Function(_P, int, int)>('net_layer');
    final bias = lib.lookupFunction<Pointer<Float> Function(_P), Pointer<Float> Function(_P)>('net_bias');
    _net = lib.lookupFunction<_P Function(Size, Size), _P Function(int, int)>('net_new')(inputs, outputs);
    for (final (:w, :b) in net.layers) {
      final outs = b.length, ins = w.length ~/ outs;
      final columns = layer(_net, ins, outs).asTypedList(ins * outs);
      for (var o = 0; o < outs; o++) {
        for (var k = 0; k < ins; k++) {
          columns[k * outs + o] = w[o * ins + k];
        }
      }
      bias(_net).asTypedList(outs).setAll(0, b);
    }
    _input = lib.lookupFunction<Pointer<Double> Function(_P), Pointer<Double> Function(_P)>('net_input')(_net).asTypedList(inputs);
    _output = lib.lookupFunction<Pointer<Float> Function(_P), Pointer<Float> Function(_P)>('net_output')(_net).asTypedList(outputs);
    _forward = lib.lookupFunction<Void Function(_P), void Function(_P)>('net_forward', isLeaf: true);
  }

  late final _P _net;
  late final Float64List _input;
  late final Float32List _output;
  late final void Function(_P) _forward;

  /// The outputs for [x]; valid until the next call.
  Float32List forward(Float64List x) {
    _input.setAll(0, x);
    _forward(_net);
    return _output;
  }
}
