import 'package:flutter/services.dart';
import 'package:gin_engine/gin_engine.dart';

import 'net_asset.dart';

/// The dealing network's weights in the app's assets, in the engine's `GNN1`
/// format: [dealInputs] in, [dealOutputs] out.
const handDealAsset = 'assets/net/hand-deal.bin';

final _net = NetAsset(handDealAsset, inputs: dealInputs, outputs: dealOutputs);

/// Reads the dealing network's weights from [bundle] (the app's own by
/// default), once: later calls give the same weights. Only the Thinking
/// Neural bot needs them, so nothing loads them at start.
Future<NetWeights> loadDealWeights([AssetBundle? bundle]) => _net.load(bundle);
