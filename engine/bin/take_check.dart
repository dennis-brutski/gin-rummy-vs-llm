// How often the search and Gin Against the House take the open card, by what it does for the hand.
// take_check NET GUESSER GAMES FIRST_SEED JOBS BRIDGE (env FASTNET)
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'gath_vs.dart' show House;
import 'src/fast_net.dart';
import 'src/net_search.dart';

Future<Map<String, List<int>>> _work(List<String> a, int job) async {
  final guesser = FastNet(NetWeights.load(a[1], inputs: guessInputs + 53, outputs: guessOutputs), inputs: guessInputs + 53, outputs: guessOutputs);
  final counts = <String, List<int>>{};
  for (var g = job; g < int.parse(a[2]); g += int.parse(a[4])) {
    final seed = int.parse(a[3]) + g;
    final p = await Process.start('${a[5]}/bridge', ['tournament', '$seed']);
    unawaited(p.stderr.forEach(stderr.add));
    final house = House(p, StreamIterator(p.stdout.transform(utf8.decoder).transform(const LineSplitter())));
    final search = NetSearchPlayer('search', FastNet(NetWeights.cached(a[0])), deals: 60, margin: 1, seed: seed, guesser: guesser);
    final net = NetPlayer(a[0]);
    var s = newGame(seed);
    while (s.phase != Phase.gameOver && s.handNo < 60) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final v = viewFor(s, s.turn);
      if (v.history.length > 150) break;
      final legal = [for (final x in legalActions(s)) if (x is! BigGin) x];
      final d = (await (s.turn == 0 ? search : house).decide(v, legal)).action;
      if (s.phase != Phase.discard && legal.length > 1 && legal.any((x) => netActionIndex(x) == 2)) {
        final x = netFeatures(v, legal);
        final kind = '${s.phase == Phase.upcard ? 'first open card' : 'later discards '}, ${x[426] > 0 ? 'makes a meld' : x[425] < x[423] - 1e-9 ? 'no meld, fewer points' : 'no meld, no fewer points'}';
        final c = counts.putIfAbsent(kind, () => List.filled(5, 0));
        final took = netActionIndex(d) == 2 ? 1 : 0;
        if (s.turn == 0) {
          c[0]++;
          c[1] += took;
          c[2] += netActionIndex(net.decideNow(v, legal).action) == 2 ? 1 : 0;
        } else {
          c[3]++;
          c[4] += took;
        }
      }
      final next = apply(s, d);
      if (d is Knock || d is Gin) house.sawHand(next.lastHand!, 1);
      s = next;
    }
    await p.stdin.close();
    await p.exitCode;
  }
  return counts;
}

Future<void> main(List<String> a) async {
  final all = await Future.wait([for (var j = 0; j < int.parse(a[4]); j++) Isolate.run(() => _work(a, j))]);
  for (final k in {for (final m in all) ...m.keys}.toList()..sort()) {
    int sum(int i) => all.fold(0, (t, m) => t + (m[k]?[i] ?? 0));
    String pc(int x, int n) => n == 0 ? '-' : '${(100 * x / n).toStringAsFixed(1)}%';
    print('${k.padRight(44)} search took ${pc(sum(1), sum(0))} of ${sum(0)} (network alone ${pc(sum(2), sum(0))}); House took ${pc(sum(4), sum(3))} of ${sum(3)}');
  }
  exit(0);
}
