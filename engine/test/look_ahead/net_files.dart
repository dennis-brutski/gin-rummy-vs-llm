import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

/// Writes [net] to [path] in the JSON format and gives the path.
String writeJsonNet(String path, NetWeights net) {
  File(path).writeAsStringSync(
    jsonEncode({
      'layers': [
        for (final layer in net.toLayers()) {'w': _rows(layer), 'b': layer.b},
      ],
    }),
  );
  return path;
}

/// Writes [net] to [path] in the binary `GNN1` format and gives the path.
String writeBinaryNet(String path, NetWeights net) {
  final out = BytesBuilder()..add('GNN1'.codeUnits);
  void u32(int v) => out.add(
    (ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List(),
  );
  void f32(double v) => out.add(
    (ByteData(4)..setFloat32(0, v, Endian.little)).buffer.asUint8List(),
  );
  final layers = net.toLayers();
  u32(layers.length);
  for (final layer in layers) {
    final rows = _rows(layer);
    u32(rows.length);
    u32(rows.first.length);
    rows.expand((row) => row).forEach(f32);
    layer.b.forEach(f32);
  }
  File(path).writeAsBytesSync(out.takeBytes());
  return path;
}

/// The weights of [layer] as the files have them: a row per output.
List<List<double>> _rows(({Float64List w, Float64List b}) layer) {
  final ins = layer.w.length ~/ layer.b.length;
  return [
    for (var at = 0; at < layer.w.length; at += ins)
      layer.w.sublist(at, at + ins),
  ];
}
