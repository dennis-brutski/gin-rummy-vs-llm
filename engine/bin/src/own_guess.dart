// Spike: imagined deals from our own guessing networks (train/net/train_guess_self.py).
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'fast_net.dart';
import 'net_search.dart' show ImaginedDeal;

final class OwnGuess {
  /// [steps]: the network that deals card by card; otherwise one score per card.
  OwnGuess(String weights, {required this.steps, required int seed})
    : _random = Random(seed),
      _net = FastNet(
        NetWeights.load(weights, inputs: guessInputs + (steps ? 53 : 0), outputs: guessOutputs),
        inputs: guessInputs + (steps ? 53 : 0),
        outputs: guessOutputs,
      );

  final bool steps;
  final Random _random;
  final FastNet _net;

  List<int> hands(PlayerView v, int count) {
    final known = cardsToBits(knownOpponentCards(v)), unseen = unseenCards(v);
    if (!steps) {
      final dealer = HandDealer(known: known, unseen: unseen, outputs: _net.forward(guessFeatures(v)));
      return [for (var i = 0; i < count; i++) dealer.deal(_random)];
    }
    final x = Float64List(guessInputs + 53)..setAll(0, guessFeatures(v));
    final missing = 10 - bitsToCards(known).length;
    final odds = Float64List(52);
    Float64List? first;
    return [
      for (var i = 0; i < count; i++)
        () {
          x.fillRange(guessInputs, x.length, 0);
          var dealt = 0;
          for (var left = missing; left > 0; left--) {
            x[guessInputs + 52] = left / 10;
            // The first card's scores are the same for every deal.
            final Float64List p;
            if (dealt == 0 && first != null) {
              p = first!;
            } else {
              final y = _net.forward(x);
              var top = double.negativeInfinity;
              for (var r = unseen & ~dealt; r != 0; r &= r - 1) {
                top = max(top, y[(r & -r).bitLength - 1]);
              }
              odds.fillRange(0, 52, 0);
              for (var r = unseen & ~dealt; r != 0; r &= r - 1) {
                final c = (r & -r).bitLength - 1;
                odds[c] = exp(y[c] - top);
              }
              p = odds;
              if (dealt == 0) first = Float64List.fromList(odds);
            }
            var at = _random.nextDouble() * p.fold(0.0, (a, b) => a + b);
            var pick = -1;
            for (var r = unseen & ~dealt; r != 0; r &= r - 1) {
              pick = (r & -r).bitLength - 1;
              if ((at -= p[pick]) < 0) break;
            }
            dealt |= 1 << pick;
            x[guessInputs + pick] = 1;
          }
          return known | dealt;
        }(),
    ];
  }

  Future<List<ImaginedDeal>> worlds(PlayerView v, List<Action> legal, int count) async => [
    for (final h in hands(v, count))
      (hand: h, weight: 1.0, stock: [for (var r = unseenCards(v) & ~h; r != 0; r &= r - 1) r & -r]..shuffle(_random)),
  ];
}
