import 'package:flutter/services.dart';
import 'package:gin_engine/gin_engine.dart';

import 'net_asset.dart';

/// The guessing network's weights in the app's assets, in the engine's
/// `GNN1` format: [guessInputs] in, [guessOutputs] out.
const handGuessAsset = 'assets/net/hand-guess.bin';

final _net = NetAsset(
  handGuessAsset,
  inputs: guessInputs,
  outputs: guessOutputs,
);

/// Reads the guessing network's weights from [bundle] (the app's own by
/// default), once: later calls give the same weights. Only the debug setting
/// that shows the opponent's guess needs them, so nothing loads them at start.
Future<NetWeights> loadGuessWeights([AssetBundle? bundle]) => _net.load(bundle);
