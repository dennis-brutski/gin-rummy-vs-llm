import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:gin_engine/gin_engine.dart';

import 'search_isolate.dart';

/// Weights in the app's assets, in the engine's `GNN1` format
/// ([NetWeights.fromBytes]). [load] keeps them for this isolate; the thinking
/// bots' [SearchIsolate] takes the [bytes] and keeps its own.
final class NetAsset implements NetSource {
  NetAsset(this.path, {required this.inputs, required this.outputs});

  /// The network that plays the Neural bots' moves. The app loads it before it
  /// starts: the Neural bot and the table's overlay need it at once.
  static final neuralBot = NetAsset(
    'assets/net/neural-bot.bin',
    inputs: netInputs,
    outputs: netOutputs,
  );

  /// The network that guesses a hand. Only the debug setting that shows the
  /// opponent's guess needs it, so nothing loads it at start.
  static final handGuess = NetAsset(
    'assets/net/hand-guess.bin',
    inputs: guessInputs,
    outputs: guessOutputs,
  );

  /// The network that deals the hands the Thinking Neural bot imagines. Only
  /// that bot needs it, so nothing loads it at start.
  static final handDeal = NetAsset(
    'assets/net/hand-deal.bin',
    inputs: dealInputs,
    outputs: dealOutputs,
  );

  /// The Mega bot's network that picks the moves it compares. Only that bot
  /// needs it and [megaPlayouts], so nothing loads them at start.
  static final megaMoves = NetAsset(
    'assets/net/mega-moves.bin',
    inputs: netInputs,
    outputs: netOutputs,
  );

  /// The Mega bot's smaller, faster network that plays those moves out.
  static final megaPlayouts = NetAsset(
    'assets/net/mega-playouts.bin',
    inputs: netInputs,
    outputs: netOutputs,
  );

  final String path;
  @override
  final int inputs;
  @override
  final int outputs;

  Future<NetWeights>? _loading;
  NetWeights? _loaded;

  /// The weights, at once. Throws a [StateError] before a [load] ended.
  NetWeights get loaded =>
      _loaded ?? (throw StateError('$path is not loaded yet'));

  /// The weights from [bundle] (the app's own by default), read once: later
  /// calls give the same ones. After a failure the next call tries again.
  Future<NetWeights> load([AssetBundle? bundle]) async {
    if (_loaded case final loaded?) return loaded;
    final loading = _loading ??= _read(bundle ?? rootBundle);
    try {
      return _loaded = await loading;
    } finally {
      // Another call may have started to read again by now.
      if (identical(_loading, loading)) _loading = null;
    }
  }

  /// The file, from [bundle] (the app's own by default), read anew each time.
  @override
  Future<ByteData> bytes([AssetBundle? bundle]) async =>
      (bundle ?? rootBundle).load(path);

  Future<NetWeights> _read(AssetBundle bundle) async =>
      _parse(await bytes(bundle), inputs, outputs);

  /// Reads the numbers in an isolate of its own, which hands them over without
  /// a copy. Static, so that it gets these arguments and no more.
  static Future<NetWeights> _parse(ByteData data, int inputs, int outputs) {
    final bytes = TransferableTypedData.fromList([data]);
    return Isolate.run(
      () => NetWeights.fromBytes(
        bytes.materialize().asUint8List(),
        inputs: inputs,
        outputs: outputs,
      ),
    );
  }
}
