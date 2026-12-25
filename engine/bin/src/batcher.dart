import 'dart:convert';
import 'dart:ffi';

import 'fast_net.dart';

/// What a [Batcher] has done so far: its batches, the positions in them, and
/// how long the network took.
typedef BatchCounts = ({int batches, int rows, Duration busy});

typedef _Error = Pointer<Uint8>;

/// Plays playouts out side by side (`play_out_batched` in `native/batch.rs`).
/// One native thread owns the network and answers the calls of all isolates
/// that wait at the moment as one batch. It lives until the program ends.
final class Batcher {
  /// Runs the network of [net] in native code on the processor: the same
  /// numbers as [net], for tests.
  Batcher.rust(FastNet net)
    : library = net.library,
      _batcher = net.library.library
          .lookupFunction<Native Function(Native), Native Function(Native)>(
            'batcher_rust',
          )(Pointer.fromAddress(net.address));

  /// Runs the network of [net] on [device], `cuda` or `cpu`, with the library
  /// at [cardPath] built from `native/card.cpp`.
  ///
  /// Throws a [StateError] that says why if that does not work. A failure
  /// later on ends the program.
  Batcher.card(FastNet net, String cardPath, String device)
    : library = net.library,
      _batcher = _startCard(net, cardPath, device);

  /// The batcher at [address] of another isolate.
  Batcher.at(this.library, int address)
    : _batcher = Pointer.fromAddress(address);

  final NativeLibrary library;
  final Native _batcher;

  int get address => _batcher.address;

  static Native _startCard(FastNet net, String cardPath, String device) {
    final memory = net.library;
    final card = DynamicLibrary.open(cardPath);
    void check(_Error error) {
      if (error == nullptr) return;
      var length = 0;
      while (error[length] != 0) {
        length++;
      }
      throw StateError(utf8.decode(error.asTypedList(length)));
    }

    final name = utf8.encode(device);
    final text = memory.malloc(name.length + 1).cast<Uint8>();
    text.asTypedList(name.length + 1)
      ..setAll(0, name)
      ..[name.length] = 0;
    final made = memory.malloc(sizeOf<Native>()).cast<Native>();
    check(
      card.lookupFunction<
        _Error Function(Pointer<Uint8>, Pointer<Native>),
        _Error Function(Pointer<Uint8>, Pointer<Native>)
      >('card_new')(text, made),
    );
    final handle = made.value;
    memory
      ..free(text.cast())
      ..free(made.cast());

    final addLayer = card
        .lookupFunction<
          _Error Function(Native, Size, Size, Pointer<Float>, Pointer<Float>),
          _Error Function(Native, int, int, Pointer<Float>, Pointer<Float>)
        >('card_layer');
    for (final (:ins, :outs, :columns, :biases) in net.layers) {
      check(addLayer(handle, ins, outs, columns, biases));
    }
    return memory.library.lookupFunction<
      Native Function(Native, Native),
      Native Function(Native, Native)
    >('batcher_card')(card.lookup<Void>('card_run'), handle);
  }

  /// [PlayOut]: the results of [FastNet.playOut], as exactly as the network
  /// gives the same numbers.
  List<int> playOut(
    List<int> state,
    List<int> hands,
    List<int> stocks,
    List<int> moves,
  ) => library.playOut(_batcher, state, hands, stocks, moves, batched: true);

  BatchCounts get counts {
    final out = library.malloc(3 * 8).cast<Uint64>();
    library.library.lookupFunction<
      Void Function(Native, Pointer<Uint64>),
      void Function(Native, Pointer<Uint64>)
    >('batcher_counts')(_batcher, out);
    final counts = (
      batches: out[0],
      rows: out[1],
      busy: Duration(microseconds: out[2] ~/ 1000),
    );
    library.free(out.cast());
    return counts;
  }
}
