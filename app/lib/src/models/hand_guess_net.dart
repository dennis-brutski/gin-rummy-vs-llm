import 'package:flutter/services.dart';
import 'package:gin_engine/gin_engine.dart';

/// The guessing network's weights in the app's assets, in the engine's
/// `GNN1` format: [guessInputs] in, [guessOutputs] out.
const handGuessAsset = 'assets/net/hand-guess.bin';

Future<NetWeights>? _weights;

/// Reads the guessing network's weights from [bundle] (the app's own by
/// default), once: later calls give the same weights. Only the debug setting
/// that shows the opponent's guess needs them, so nothing loads them at start.
Future<NetWeights> loadGuessWeights([AssetBundle? bundle]) =>
    _weights ??= _load(bundle ?? rootBundle);

Future<NetWeights> _load(AssetBundle bundle) async {
  try {
    final data = await bundle.load(handGuessAsset);
    return NetWeights.fromBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      inputs: guessInputs,
      outputs: guessOutputs,
    );
  } on Object {
    _weights = null;
    rethrow;
  }
}
