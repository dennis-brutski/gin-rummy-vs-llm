// Spike: positions with the opponent's real hand, from games of the network against itself.
// guess_games NET GAMES FIRST_SEED JOBS OUT_PREFIX. A record: 1,100 inputs (byte, times 250),
// the opponent's hidden cards (int64), the game's seed (int64).
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'src/fast_net.dart';

const _share = 0.25;

int _work(String weights, int games, int first, int job, int jobs, String out) {
  final net = FastNet(NetWeights.load(weights));
  final file = File('$out-$job.bin').openSync(mode: FileMode.write);
  var written = 0;
  for (var g = job; g < games; g += jobs) {
    final seed = first + g;
    final random = Random(seed);
    final block = BytesBuilder(copy: false);
    var s = newGame(seed);
    while (s.phase != Phase.gameOver && s.handNo < 200) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final legal = [for (final a in legalActions(s)) if (a is! BigGin) a];
      if (legal.length == 1) {
        s = apply(s, legal.single);
        continue;
      }
      final v = viewFor(s, s.turn);
      if (random.nextDouble() < _share) {
        final x = guessFeatures(v);
        final row = Uint8List(guessInputs + 16);
        for (var i = 0; i < guessInputs; i++) {
          row[i] = (x[i] * 250).round().clamp(0, 255);
        }
        final hidden = cardsToBits(s.hands[1 - s.turn]) & ~cardsToBits(knownOpponentCards(v));
        ByteData.sublistView(row)
          ..setInt64(guessInputs, hidden, Endian.little)
          ..setInt64(guessInputs + 8, seed, Endian.little);
        block.add(row);
        written++;
      }
      final y = net.forward(netFeatures(v, legal));
      var best = legal.first;
      for (final a in legal) {
        if (y[netActionIndex(a)] > y[netActionIndex(best)]) best = a;
      }
      s = apply(s, best);
    }
    file.writeFromSync(block.takeBytes());
  }
  file.closeSync();
  return written;
}

Future<void> main(List<String> args) async {
  final [net, games, first, jobs, out] = args;
  final n = int.parse(jobs), g = int.parse(games), f = int.parse(first);
  final watch = Stopwatch()..start();
  final counts = await Future.wait([for (var j = 0; j < n; j++) Isolate.run(() => _work(net, g, f, j, n, out))]);
  print('$g games, ${counts.reduce((a, b) => a + b)} positions, ${watch.elapsed.inSeconds} s');
}
