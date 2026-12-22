// Spike: are kings a player still holds guessed too low? Positions where that player threw no king
// and shows at least 2 taken cards, as in the owner's screenshot. king_check NET GUESS_A FOLDER STYLE GAMES NEW_B
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'src/fast_net.dart';
import 'src/own_guess.dart';
import 'src/styled_player.dart';

Future<void> main(List<String> a) async {
  final style = a[3];
  final me = NetPlayer(a[0]);
  // `keeper`: the network, but it keeps high pairs.
  final other = style == 'net' ? me : style == 'keeper' ? StyledPlayer(FastNet(NetWeights.load(a[0])), keepFrom: 10) : botByName(style, 1);
  final old = NetWeights.load(a[1], inputs: guessInputs, outputs: guessOutputs);
  final once = NetWeights.load('${a[2]}/once.json', inputs: guessInputs, outputs: guessOutputs);
  final steps = OwnGuess('${a[2]}/steps.json', steps: true, seed: 1);
  final mixed = OwnGuess('${a[2]}/${a[5]}.json', steps: true, seed: 1);
  const names = ['old', 'A', 'B', 'new B'];
  // rank group -> [n, held, predictions...]; and for each net: low guesses (< 5%) on kings.
  final sums = <String, List<double>>{};
  final low = {for (final n in names) n: [0.0, 0.0, 0.0]};
  for (var g = 0; g < int.parse(a[4]); g++) {
    var s = newGame(31000000 + g);
    for (var hand = 0; hand < 4 && s.phase != Phase.gameOver; hand++) {
      while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
        final legal = legalActions(s), v = viewFor(s, s.turn);
        if (v.history.length > 150) break; // endless: both keep taking discards
        if (s.turn == 0 && s.phase == Phase.draw && legal.length > 1) {
          final threw = [for (final m in v.history) if (m.seat == 1) if (m.action case Discard(:final card)) card];
          final known = cardsToBits(knownOpponentCards(v));
          if (threw.length >= 3 && bitsToCards(known).length >= 2 && !threw.any((c) => c.rank == 13)) {
            final unseen = unseenCards(v);
            List<double> of(NetWeights w) => HandDealer(known: known, unseen: unseen, outputs: w.forward(guessFeatures(v))).chances();
            List<double> dealt(OwnGuess g) {
              final b = List.filled(52, 0.0);
              const deals = 200;
              for (final h in g.hands(v, deals)) {
                for (final c in bitsToCards(h)) {
                  b[cardsToBits([c]).bitLength - 1] += 1 / deals;
                }
              }
              return b;
            }

            final p = [of(old), of(once), dealt(steps), dealt(mixed)];
            final real = cardsToBits(s.hands[1]);
            for (final c in bitsToCards(unseen)) {
              final bit = cardsToBits([c]), i = bit.bitLength - 1;
              final held = real & bit != 0 ? 1.0 : 0.0;
              final row = sums.putIfAbsent(c.rank == 13 ? 'kings' : c.rank >= 10 ? '10 to queen' : 'below 10', () => List.filled(6, 0));
              row[0]++;
              row[1] += held;
              for (var n = 0; n < 4; n++) {
                row[2 + n] += p[n][i];
                if (c.rank == 13 && p[n][i] < 0.05) {
                  final l = low[names[n]]!;
                  l[0]++;
                  l[1] += held;
                  l[2] += p[n][i];
                }
              }
            }
          }
        }
        s = apply(s, (await (s.turn == 0 ? me : other).decide(v, legal)).action);
      }
      if (s.phase != Phase.handOver) break;
      s = nextHand(s);
    }
  }
  String pc(double x) => '${(100 * x).toStringAsFixed(1)}%';
  print('== against $style');
  for (final k in ['kings', '10 to queen', 'below 10']) {
    final r = sums[k]!;
    print('$k (${r[0].round()}): really held ${pc(r[1] / r[0])}; old ${pc(r[2] / r[0])}, A ${pc(r[3] / r[0])}, B ${pc(r[4] / r[0])}, new B ${pc(r[5] / r[0])}');
  }
  for (final n in names) {
    final l = low[n]!;
    print('kings $n put under 5% (${l[0].round()}): said ${pc(l[2] / l[0])}, really held ${pc(l[1] / l[0])}');
  }
}
