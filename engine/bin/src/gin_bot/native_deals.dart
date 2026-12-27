import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/deal_results.dart';
import 'package:gin_engine/src/win_chances.dart';

import '../fast_net.dart';
import '../playouts.dart';

/// The networks of [fastNetAt] in this isolate.
final _nets = <(String, int), FastNet>{};

/// The playing network that has [address] in the library at [path], for this
/// isolate: made once, for a [FastNet] is never freed.
FastNet fastNetAt(String path, int address) => _nets.putIfAbsent((
  path,
  address,
), () => FastNet.at(NativeLibrary(path), address));

/// The `work` of a [NetSearchPlayer] with the same [dealing], [table] and
/// [seed]: the deals it would imagine itself, played out in native code with
/// [playouts].
///
/// The native code counts big gin as gin and has no draw after 20 turns
/// without a stock draw. Other isolates can take the function: they share the
/// native network.
DealsWork nativeDeals({
  required FastNet playouts,
  required NetWeights dealing,
  required WinChances table,
  required int seed,
}) {
  // A pointer can't be sent to an isolate, an address can.
  final path = playouts.library.path;
  final address = playouts.address;
  return (part) {
    final (:seen, :legal, :moves, :from, :count) = part;
    final view = seen.view;
    final dealer = ViewDealer(
      seen,
      dealing,
      seed: NetSearchPlayer.dealSeed(seed, view),
    );
    final deals = [for (var n = from; n < from + count; n++) dealer.deal(n)];
    final out = fastNetAt(path, address).playOut(
      playoutState(seen, legal),
      [for (final deal in deals) deal.hand],
      [for (final deal in deals) ...deal.stock],
      [for (final move in moves) netActionIndex(move)],
    );
    return [
      for (var i = 0; i < moves.length; i++)
        [
          // Each playout has two numbers, its points first.
          for (var n = 0; n < count; n++)
            winStepsAfter(out[2 * (n * moves.length + i)], view, table),
        ],
    ];
  };
}
