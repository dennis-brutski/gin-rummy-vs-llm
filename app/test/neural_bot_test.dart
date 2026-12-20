import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/bot_catalog.dart';
import 'package:gin_app/src/models/neural_bot.dart';
import 'package:gin_engine/gin_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the weights asset loads with the sizes of the engine', () async {
    final weights = await loadNeuralWeights();
    expect(weights.layers.first.w.length ~/ weights.layers.first.b.length,
        netInputs);
    expect(weights.layers.last.b.length, netOutputs);
    expect(weights.forward(Float64List(netInputs)), hasLength(netOutputs));
  });

  test('the Neural bot plays a whole game against Greedy, all legal', () async {
    await loadNeuralWeights();
    final neural = botById('neural')!.newPlayer();
    expect(neural, isA<NetPlayer>());
    // playGame throws a StateError on an illegal move.
    final record = await playGame([neural, GreedyPlayer()], 7);
    expect(record.winner, isNotNull);
  });
}
