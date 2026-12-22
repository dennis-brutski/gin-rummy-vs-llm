import 'package:flutter/services.dart';
import 'package:gin_engine/gin_engine.dart';

/// The Neural bot's weights in the app's assets, in the engine's `GNN1`
/// format ([NetWeights.fromBytes]).
const neuralBotAsset = 'assets/net/neural-bot.bin';

NetWeights? _weights;

/// Reads the Neural bot's weights from [bundle] (the app's own by default),
/// once: later calls give the same weights. The app awaits it before it
/// starts, so that [newNeuralPlayer] can build the bot at once.
Future<NetWeights> loadNeuralWeights([AssetBundle? bundle]) async {
  final loaded = _weights;
  if (loaded != null) return loaded;
  final data = await (bundle ?? rootBundle).load(neuralBotAsset);
  return _weights ??= NetWeights.fromBytes(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

/// The Neural bot, deciding on the main isolate: a move takes about a
/// millisecond. Throws a [StateError] before [loadNeuralWeights] ended.
NetPlayer newNeuralPlayer() => NetPlayer.withWeights(
  _weights ?? (throw StateError('The Neural bot weights are not loaded yet')),
);
