import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

/// One layer of random weights.
NetWeights randomNet(int inputs, int outputs, int seed) {
  final random = Random(seed);
  Float64List values(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) random.nextDouble() - .5,
  ]);
  return NetWeights([(w: values(inputs * outputs), b: values(outputs))]);
}

/// One layer that gives [bias] by output, 0 elsewhere, plus [weights] by
/// (output, input).
NetWeights fixedNet(
  int inputs,
  int outputs,
  Map<int, double> bias, [
  Map<(int, int), double> weights = const {},
]) {
  final w = Float64List(inputs * outputs);
  weights.forEach((at, v) => w[at.$1 * inputs + at.$2] = v);
  final b = Float64List(outputs);
  bias.forEach((o, v) => b[o] = v);
  return NetWeights([(w: w, b: b)]);
}

/// Takes the top card and throws a card whenever it can, so that no hand
/// between two of it ends.
final NetWeights neverEnds = fixedNet(netInputs, netOutputs, {
  2: 50,
  for (var o = 55; o < netOutputs; o++) o: -50,
});
