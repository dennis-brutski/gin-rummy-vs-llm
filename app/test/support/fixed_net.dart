import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

/// Makes a Level 1 bot whose network ignores the position: it gives each of the
/// moves in [chances] its chance, and any other move next to none. Counts how
/// often the bot is made.
class FixedNet {
  FixedNet(this.chances);

  final Map<Action, double> chances;
  int made = 0;

  NetPlayer call() {
    made++;
    final scores = Float64List(netOutputs)..fillRange(0, netOutputs, -50);
    chances.forEach((a, chance) => scores[netActionIndex(a)] = log(chance));
    return NetPlayer.withWeights(
      NetWeights([(w: Float64List(netInputs * netOutputs), b: scores)]),
    );
  }
}
