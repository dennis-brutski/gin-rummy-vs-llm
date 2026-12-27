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

/// Two layers of random weights.
NetWeights twoLayers(int inputs, int outputs, int seed) {
  final random = Random(seed);
  Float64List values(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) random.nextDouble() - .5,
  ]);
  return NetWeights([
    (w: values(inputs * 24), b: values(24)),
    (w: values(24 * outputs), b: values(outputs)),
  ]);
}

/// Two layers that play about as Careful but knock whenever they may, so that
/// games are short.
NetWeights quickNet() {
  final random = Random(6);
  Float64List noise(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) (random.nextDouble() - .5) / 5,
  ]);
  final first = noise(netInputs * netOutputs);
  final second = noise(netOutputs * netOutputs);
  for (var o = 0; o < netOutputs; o++) {
    first[o * netInputs + NetInput.carefulMove.start + o] += 2;
    second[o * netOutputs + o] += 2;
  }
  final bias = noise(netOutputs);
  for (var card = 0; card < 52; card++) {
    bias[NetOutput.knock.start + card] += 9;
    bias[NetOutput.gin.start + card] += 20;
  }
  return NetWeights([(w: first, b: noise(netOutputs)), (w: second, b: bias)]);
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
