import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/hand_guess_net.dart';
import 'package:gin_engine/gin_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the guess weights asset loads with the sizes of the guess', () async {
    final weights = await loadGuessWeights();
    expect(
      weights.layers.first.w.length ~/ weights.layers.first.b.length,
      guessInputs,
    );
    expect(weights.layers.last.b.length, guessOutputs);
    expect(weights.forward(Float64List(guessInputs)), hasLength(guessOutputs));
    expect(await loadGuessWeights(), same(weights));
  });

  test('the guess of a real view: the hidden cards add up', () async {
    final weights = await loadGuessWeights();
    final s = newGame(3);
    final view = viewFor(s, 1);
    final chances = guessChances(view, weights);
    final hidden = chances.values.reduce((a, b) => a + b);
    expect(hidden, closeTo(10, 1e-6));
  });
}
