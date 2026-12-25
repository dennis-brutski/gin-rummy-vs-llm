import 'dart:ffi';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

typedef Native = Pointer<Void>;

typedef _PlayOutC = Void Function(
  Native net,
  Pointer<Int64> state,
  Size deals,
  Pointer<Int64> hands,
  Pointer<Int64> stocks,
  Pointer<Int64> moves,
  Size moveCount,
  Pointer<Int64> knockAt,
  Pointer<Int64> out,
);
typedef _PlayOutDart = void Function(
  Native,
  Pointer<Int64>,
  int,
  Pointer<Int64>,
  Pointer<Int64>,
  Pointer<Int64>,
  int,
  Pointer<Int64>,
  Pointer<Int64>,
);

/// Plays every move of `moves` out on every deal: the points of the player to
/// move and a number that depends on all moves played, per deal and move. See
/// `play_out` in `native/playout.rs`; `state` is that of `playouts.dart`.
typedef PlayOut = List<int> Function(
  List<int> state,
  List<int> hands,
  List<int> stocks,
  List<int> moves,
);

/// The library built from `native/playout.rs`.
final class NativeLibrary {
  NativeLibrary(this.path) : library = DynamicLibrary.open(path);

  final String path;
  final DynamicLibrary library;

  late final malloc = DynamicLibrary.process()
      .lookupFunction<Native Function(Size), Native Function(int)>('malloc');
  late final free = DynamicLibrary.process()
      .lookupFunction<Void Function(Native), void Function(Native)>('free');

  // Not leaf calls: other isolates must be able to collect garbage meanwhile.
  late final _playOut = library.lookupFunction<_PlayOutC, _PlayOutDart>(
    'play_out',
  );
  late final _playOutBatched = library.lookupFunction<_PlayOutC, _PlayOutDart>(
    'play_out_batched',
  );

  /// [PlayOut] with `play_out` and a network, or [batched] with
  /// `play_out_batched` and a batcher.
  List<int> playOut(
    Native player,
    List<int> state,
    List<int> hands,
    List<int> stocks,
    List<int> moves, {
    required bool batched,
  }) {
    // Every seat may knock with as many points as the rules allow.
    final knockAt = List.filled(moves.length + hands.length, mostKnockDeadwood);
    final outs = 2 * hands.length * moves.length;
    final parts = [state, hands, stocks, moves, knockAt];
    final size = parts.fold(outs, (sum, part) => sum + part.length);
    final block = malloc(8 * size).cast<Int64>();
    final all = block.asTypedList(size);
    final at = <Pointer<Int64>>[];
    var next = 0;
    for (final part in parts) {
      at.add(block + next);
      all.setAll(next, part);
      next += part.length;
    }
    (batched ? _playOutBatched : _playOut)(
      player,
      at[0],
      hands.length,
      at[1],
      at[2],
      at[3],
      moves.length,
      at[4],
      block + next,
    );
    final result = all.sublist(next);
    free(block.cast());
    return result;
  }
}

/// Where a network's layer is in native memory: `ins × outs` weights, all of
/// an input's together, and `outs` biases.
typedef NativeLayer = ({
  int ins,
  int outs,
  Pointer<Float> columns,
  Pointer<Float> biases,
});

/// A network in native code, in single precision. It is never freed: a run
/// needs its networks to the end.
final class FastNet {
  FastNet(
    this.library,
    NetWeights net, {
    this.inputs = netInputs,
    this.outputs = netOutputs,
  }) : _net = library.library
           .lookupFunction<
             Native Function(Size, Size),
             Native Function(int, int)
           >('net_new')(inputs, outputs) {
    final layer = library.library
        .lookupFunction<
          Pointer<Float> Function(Native, Size, Size),
          Pointer<Float> Function(Native, int, int)
        >('net_layer');
    final bias = library.library
        .lookupFunction<
          Pointer<Float> Function(Native),
          Pointer<Float> Function(Native)
        >('net_bias');
    for (final (:w, :b) in net.toLayers()) {
      final outs = b.length, ins = w.length ~/ outs;
      final columns = layer(_net, ins, outs), biases = bias(_net);
      // `w` has all of an output's weights together.
      final to = columns.asTypedList(w.length);
      for (var o = 0; o < outs; o++) {
        for (var k = 0; k < ins; k++) {
          to[k * outs + o] = w[o * ins + k];
        }
      }
      biases.asTypedList(outs).setAll(0, b);
      layers.add((ins: ins, outs: outs, columns: columns, biases: biases));
    }
  }

  /// The network at [address] of another isolate: it shares the weights.
  FastNet.at(
    this.library,
    int address, {
    this.inputs = netInputs,
    this.outputs = netOutputs,
  }) : _net = library.library
           .lookupFunction<Native Function(Native), Native Function(Native)>(
             'net_share',
           )(Pointer.fromAddress(address));

  final NativeLibrary library;
  final int inputs;
  final int outputs;
  final Native _net;

  /// Its layers; empty for [FastNet.at].
  final layers = <NativeLayer>[];

  int get address => _net.address;

  late final Float64List _input = library.library
      .lookupFunction<
        Pointer<Double> Function(Native),
        Pointer<Double> Function(Native)
      >('net_input')(_net)
      .asTypedList(inputs);
  late final Float32List _output = library.library
      .lookupFunction<
        Pointer<Float> Function(Native),
        Pointer<Float> Function(Native)
      >('net_output')(_net)
      .asTypedList(outputs);
  late final _forward = library.library
      .lookupFunction<Void Function(Native), void Function(Native)>(
        'net_forward',
        isLeaf: true,
      );
  late final _deal = library.library
      .lookupFunction<
        Void Function(
          Native,
          Uint64,
          Uint64,
          Size,
          Size,
          Uint64,
          Pointer<Int64>,
          Pointer<Int64>,
        ),
        void Function(
          Native,
          int,
          int,
          int,
          int,
          int,
          Pointer<Int64>,
          Pointer<Int64>,
        )
      >('deal_hands');

  /// The outputs for [x]; valid until the next call.
  Float32List forward(Float64List x) {
    _input.setAll(0, x);
    _forward(_net);
    return _output;
  }

  /// [PlayOut], one playout after the other.
  List<int> playOut(
    List<int> state,
    List<int> hands,
    List<int> stocks,
    List<int> moves,
  ) => library.playOut(_net, state, hands, stocks, moves, batched: false);

  /// [count] hands the opponent of [seen] may hold and, one after the other,
  /// their stocks, top card last. This must be a dealing network, from
  /// [dealInputs] to [dealOutputs] numbers.
  (List<int> hands, List<int> stocks) deal(
    SeatKnowledge seen, {
    required int count,
    required int seed,
  }) {
    seen.checkUnseen();
    final size = count * (1 + seen.view.stockCount);
    final block = library.malloc(8 * size).cast<Int64>();
    _input.setAll(0, guessFeatures(seen));
    _deal(
      _net,
      seen.opponentHolds,
      seen.unseen,
      seen.missing,
      count,
      seed,
      block,
      block + count,
    );
    final all = block.asTypedList(size);
    final result = (all.sublist(0, count), all.sublist(count));
    library.free(block.cast());
    return result;
  }
}
