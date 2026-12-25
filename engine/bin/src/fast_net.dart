import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

typedef _P = Pointer<Void>;

/// The arithmetic of [NetWeights.forward] in native code (env FASTNET: the library). Never freed: the isolates of a
/// program share one with [FastNet.at], which also keeps it in the processor's cache.
final class FastNet {
  factory FastNet(NetWeights net, {int inputs = netInputs, int outputs = netOutputs}) {
    final lib = _lib;
    final layer = lib.lookupFunction<Pointer<Float> Function(_P, Size, Size), Pointer<Float> Function(_P, int, int)>('net_layer');
    final bias = lib.lookupFunction<Pointer<Float> Function(_P), Pointer<Float> Function(_P)>('net_bias');
    final made = lib.lookupFunction<_P Function(Size, Size), _P Function(int, int)>('net_new')(inputs, outputs);
    for (final (:w, :b) in net.layers) {
      final outs = b.length, ins = w.length ~/ outs;
      final columns = layer(made, ins, outs).asTypedList(ins * outs);
      for (var o = 0; o < outs; o++) {
        for (var k = 0; k < ins; k++) {
          columns[k * outs + o] = w[o * ins + k];
        }
      }
      bias(made).asTypedList(outs).setAll(0, b);
    }
    return FastNet._(made, inputs, outputs);
  }

  /// The network at [address] of another isolate, with an input and an output of its own.
  FastNet.at(int address, {int inputs = netInputs, int outputs = netOutputs})
    : this._(_lib.lookupFunction<_P Function(_P), _P Function(_P)>('net_share')(_P.fromAddress(address)), inputs, outputs);

  FastNet._(this._net, this.inputs, int outputs) {
    final lib = _lib;
    _input = lib.lookupFunction<Pointer<Double> Function(_P), Pointer<Double> Function(_P)>('net_input')(_net).asTypedList(inputs);
    _output = lib.lookupFunction<Pointer<Float> Function(_P), Pointer<Float> Function(_P)>('net_output')(_net).asTypedList(outputs);
    _forward = lib.lookupFunction<Void Function(_P), void Function(_P)>('net_forward', isLeaf: true);
  }

  final int inputs;
  final _P _net;
  int get address => _net.address;
  late final Float64List _input;
  late final Float32List _output;
  late final void Function(_P) _forward;

  /// The outputs for [x]; valid until the next call.
  Float32List forward(Float64List x) {
    _input.setAll(0, x);
    _forward(_net);
    return _output;
  }

  static final _lib = DynamicLibrary.open(Platform.environment['FASTNET']!);
  static final _alloc = DynamicLibrary.process().lookupFunction<_P Function(Size), _P Function(int)>('malloc');
  static final _free = DynamicLibrary.process().lookupFunction<Void Function(_P), void Function(_P)>('free');
  static final _playOut = _lib.lookupFunction<
    Void Function(_P, Pointer<Int64>, Size, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, Size, Pointer<Int64>, Pointer<Int64>),
    void Function(_P, Pointer<Int64>, int, Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, int, Pointer<Int64>, Pointer<Int64>)
  >('play_out');
  static final _deal = _lib.lookupFunction<
    Void Function(_P, Uint64, Uint64, Size, Size, Uint64, Pointer<Int64>, Pointer<Int64>),
    void Function(_P, int, int, int, int, int, Pointer<Int64>, Pointer<Int64>)
  >('deal_hands');

  /// Points and a trace of the moves, per deal and move: see native/playout.rs.
  /// [knockAt]: `FastHand.knockAt` of the player after each move, then of the opponent on each deal.
  List<int> playOut(List<int> state, List<int> hands, List<int> stocks, List<int> moves, List<int> knockAt) {
    final out = 2 * hands.length * moves.length;
    final size = state.length + hands.length + stocks.length + moves.length + knockAt.length + out;
    final block = _alloc(8 * size).cast<Int64>();
    final all = block.asTypedList(size);
    final h = state.length, s = h + hands.length, m = s + stocks.length, w = m + moves.length, o = w + knockAt.length;
    all..setAll(0, state)..setAll(h, hands)..setAll(s, stocks)..setAll(m, moves)..setAll(w, knockAt);
    _playOut(_net, block, hands.length, block + h, block + s, block + m, moves.length, block + w, block + o);
    final result = all.sublist(o);
    _free(block.cast());
    return result;
  }

  /// [count] opponent hands and their stocks, by the card-by-card guessing network.
  (List<int>, List<int>) deal(Float64List features, {required int known, required int unseen, required int missing, required int count, required int seed}) {
    var stock = -missing;
    for (var r = unseen; r != 0; r &= r - 1) {
      stock++;
    }
    final block = _alloc(8 * count * (1 + stock)).cast<Int64>();
    _input.setAll(0, features);
    _deal(_net, known, unseen, missing, count, seed, block, block + count);
    final all = block.asTypedList(count * (1 + stock));
    final result = (all.sublist(0, count), all.sublist(count));
    _free(block.cast());
    return result;
  }
}
