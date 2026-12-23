import 'package:flutter/services.dart';
import 'package:gin_engine/gin_engine.dart';

/// Weights in the app's assets, in the engine's `GNN1` format, that only some
/// games need: read when first asked for, and then kept.
final class NetAsset {
  NetAsset(this.path, {required this.inputs, required this.outputs});

  final String path;
  final int inputs;
  final int outputs;

  Future<NetWeights>? _weights;

  /// The weights from [bundle] (the app's own by default), read once: later
  /// calls give the same ones. After a failure the next call tries again.
  Future<NetWeights> load([AssetBundle? bundle]) =>
      _weights ??= _read(bundle ?? rootBundle);

  Future<NetWeights> _read(AssetBundle bundle) async {
    try {
      final data = await bundle.load(path);
      return NetWeights.fromBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        inputs: inputs,
        outputs: outputs,
      );
    } on Object {
      _weights = null;
      rethrow;
    }
  }
}
