// Spike: the chance to win the game from every score, from the hands of a network playing itself.
// win_table NET.gnn GAMES SEED JOBS OUT.json (env FASTNET: the library)
// The first half of the games makes the table (use it with env WIN_TABLE). The other half checks it at the start of
// every hand: how well it and Careful's table foretell the real winner of the game.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'src/fast_net.dart';

/// A hand's start: the dealer's score, the other's, the points the dealer then got (less those of the other), and
/// whether the dealer won the game.
typedef _Hand = (int dealer, int other, int points, bool won);
typedef _Job = ({String net, int games, int seed, int job, int jobs});

List<List<_Hand>> _play(_Job o) {
  final net = FastNet(NetWeights.fromBytes(File(o.net).readAsBytesSync()));
  final games = <List<_Hand>>[];
  for (var g = o.job; g < o.games; g += o.jobs) {
    final hands = <(int, int, int, int)>[];
    var s = newGame(o.seed + g);
    while (s.phase != Phase.gameOver) {
      if (s.phase == Phase.handOver) s = nextHand(s);
      final start = s, d = s.dealer;
      while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
        final legal = legalActions(s), view = viewFor(s, s.turn);
        // Two players can take each other's discards for ever: leave such a game out.
        if (view.history.length > 150) break;
        final y = net.forward(netFeatures(view, legal));
        s = apply(s, legal.reduce((a, b) => y[netActionIndex(b)] > y[netActionIndex(a)] ? b : a));
      }
      if (s.phase != Phase.handOver && s.phase != Phase.gameOver) break;
      int gained(int seat) => s.scores[seat] - start.scores[seat];
      hands.add((d, start.scores[d], start.scores[1 - d], gained(d) - gained(1 - d)));
    }
    if (s.phase != Phase.gameOver) continue;
    final winner = s.lastHand!.winner;
    games.add([for (final (d, mine, theirs, points) in hands) (mine, theirs, points, d == winner)]);
  }
  return games;
}

Future<List<List<_Hand>>> _isolated(_Job o) => Isolate.run(() => _play(o));

Future<List<List<_Hand>>> _all(String net, int games, int seed, int jobs) async => [
  for (final part in await Future.wait([for (var j = 0; j < jobs; j++) _isolated((net: net, games: games, seed: seed, job: j, jobs: jobs))])) ...part,
];

Future<void> main(List<String> args) async {
  final [net, gamesText, seedText, jobsText, out] = args;
  final half = int.parse(gamesText) ~/ 2, seed = int.parse(seedText), jobs = int.parse(jobsText);
  final clock = Stopwatch()..start();
  final counts = <int, int>{};
  for (final (_, _, points, _) in (await _all(net, half, seed, jobs)).expand((g) => g)) {
    counts[points] = (counts[points] ?? 0) + 1;
  }
  File(out).writeAsStringSync(jsonEncode({for (final k in counts.keys.toList()..sort()) '$k': counts[k]}));
  final own = WinChances(counts), careful = WinChances.careful;
  final check = await _all(net, half, seed + half, jobs);
  print('${counts.values.reduce((a, b) => a + b)} hands made the table, ${check.length} other games check it, ${clock.elapsed.inSeconds} s');

  double said(WinChances t, _Hand h) => (t.steps(mine: h.$1, theirs: h.$2, dealing: true) / WinChances.certain).clamp(0.001, 0.999);
  double surprise(WinChances t, _Hand h) => -log(h.$4 ? said(t, h) : 1 - said(t, h));
  // Per game, how much less the new table is surprised; games are independent, hands of one game are not.
  final gain = [for (final g in check) g.fold(0.0, (t, h) => t + surprise(careful, h) - surprise(own, h))];
  final mean = gain.reduce((a, b) => a + b) / gain.length;
  final error = 1.96 * sqrt(gain.fold(0.0, (t, x) => t + pow(x - mean, 2)) / gain.length / gain.length);
  print('surprise saved per game: ${(1000 * mean).toStringAsFixed(2)} ± ${(1000 * error).toStringAsFixed(2)} thousandths (above 0: the new table is better)');
  print('dealer\'s lead   hands   won   Careful\'s table   own table');
  for (var lead = -90; lead < 90; lead += 20) {
    final at = [for (final g in check) for (final h in g) if (h.$1 - h.$2 >= lead && h.$1 - h.$2 < lead + 20) h];
    if (at.isEmpty) continue;
    String p(double Function(_Hand) f) => '${(100 * at.fold(0.0, (t, h) => t + f(h)) / at.length).toStringAsFixed(1)}%';
    print('${'$lead to ${lead + 19}'.padRight(14)}${'${at.length}'.padLeft(7)}   ${p((h) => h.$4 ? 1 : 0)}   ${p((h) => said(careful, h))}   ${p((h) => said(own, h))}');
  }
}
