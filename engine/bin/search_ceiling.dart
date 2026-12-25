// What better values could gain at most: the search's picks with few and many deals, judged by an independent
// search with 2,000 deals over more moves. search_ceiling NET GUESSER POSITIONS FIRST_SEED JOBS. Env FASTNET.
// Env RECORD: positions of the first player's decisions in the games search_vs recorded there, from game FIRST_SEED on,
// instead of the network against itself.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';

import 'src/fast_net.dart';
import 'src/net_search.dart';

// Deals played out, margin, deals of the second opinion network (env SECOND), its weight.
const _seconds = [
  ('60 deals, margin 1 (today)', 60, 1.0, 0, 0.0),
  ('240 deals, margin 1', 240, 1.0, 0, 0.0),
  ('960 deals, margin 0', 960, 0.0, 0, 0.0),
  ('second opinion alone, 500 hands', 2, 0.0, 500, 1.0),
  ('half and half, 60 deals + 500 hands', 60, 0.0, 500, 0.5),
  ('half and half, margin 1', 60, 1.0, 500, 0.5),
  ('only takes out luck, 60 + 500', 60, 0.0, 500, 0.0),
  ('only takes out luck, margin 1', 60, 1.0, 500, 0.0),
];

// Without SECOND: deals, margin, the most deals for close moves, and when a move counts as clearly worse. The names
// with "8 moves" compare up to 8 moves instead of 4.
const _more = [
  // Tried 2026-12-25 against 60 to 960 with 4 moves at 1.5 errors: the first one here gained 0.090 ± 0.024.
  ('120 to 1920, out at 2 errors, 8 moves', 120, 0.0, 1920, 2.0),
  ('120 to 3840, out at 2 errors, 8 moves', 120, 0.0, 3840, 2.0),
];
final _record = Platform.environment['RECORD'];
final _second = Platform.environment['SECOND'];
final _tried = _second == null ? _more : _seconds;

Future<List<List<double>>> _work(List<String> a, int job) async {
  final net = FastNet(NetWeights.load(a[0]));
  final guesser = FastNet(NetWeights.load(a[1], inputs: guessInputs + 53, outputs: guessOutputs), inputs: guessInputs + 53, outputs: guessOutputs);
  final jobs = int.parse(a[4]);
  final second = _second == null ? null : FastNet(NetWeights.load(_second!, inputs: secondInputs), inputs: secondInputs);
  final spent = [for (final _ in _tried) Stopwatch()];
  NetSearchPlayer search(int deals, double margin, int seed, bool wide, [int extra = 0, double y = 0]) =>
      NetSearchPlayer('s', net, deals: deals, margin: margin, seed: seed, guesser: guesser, keep: wide ? 8 : 4, floor: wide ? 0.001 : 0.01, second: extra > 0 ? second : null, secondDeals: second == null ? 0 : extra, weight: second == null ? 0 : y,
        most: second == null ? extra : 0, surely: y);
  final rows = <List<double>>[];
  final wanted = int.parse(a[2]) ~/ jobs;

  Future<void> measure(PlayerView v, List<Action> legal, int seed) async {
    final probe = search(2, 0, seed, false);
    await probe.decide(v, legal);
    if (probe.searched != 1) return;
    final judge = search(2000, 0, seed + 50000000, true);
    await judge.decide(v, legal);
    final value = judge.chances, own = value.values.first;
    final row = <double>[];
    for (final (i, t) in _tried.indexed) {
      spent[i].start();
      final pick = await search(t.$2, t.$3, seed + (i + 1) * 1000000, t.$1.contains('8 moves'), t.$4, t.$5).decide(v, legal);
      spent[i].stop();
      row.add(100 * (value[netActionIndex(pick.action)]! - own));
    }
    rows.add(row);
  }

  final record = _record == null ? null : File(_record!).readAsLinesSync();
  for (var g = job; rows.length < wanted && (record == null || int.parse(a[3]) + g < record.length); g += jobs) {
    final seed = int.parse(a[3]) + g;
    final random = Random(seed);
    final player = NetPlayer(a[0]);
    final game = record == null ? null : jsonDecode(record[seed]) as Map<String, dynamic>;
    final moves = (game?['moves'] as List?)?.cast<List<dynamic>>().iterator;
    var s = newGame(game?['seed'] as int? ?? seed);
    while (s.phase != Phase.gameOver && s.handNo < 60) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      if (moves != null && !moves.moveNext()) break;
      final v = viewFor(s, s.turn);
      if (v.history.length > 150) break;
      final legal = [for (final x in legalActions(s)) if (x is! BigGin) x];
      final ours = game == null || !('${(game['players'] as List)[s.turn]}').startsWith('house');
      if (ours && legal.length > 1 && random.nextInt(game == null ? 25 : 8) == 0) await measure(v, legal, seed);
      s = apply(s, moves != null ? actionFromId(moves.current[0] as String) : (await player.decide(v, legal)).action);
    }
  }
  if (job == 0) print('ms per searched decision: ${[for (final w in spent) (w.elapsedMilliseconds / rows.length).round()]}');
  return rows;
}

Future<void> main(List<String> a) async {
  final watch = Stopwatch()..start();
  final rows = (await Future.wait([for (var j = 0; j < int.parse(a[4]); j++) Isolate.run(() => _work(a, j))])).expand((x) => x).toList();
  print('${rows.length} searched decisions, ${watch.elapsed.inSeconds} s; gain over the network\'s own move, in points of win chance ± 95%');
  (double, double) mean(Iterable<double> x) {
    final m = x.reduce((a, b) => a + b) / rows.length;
    return (m, 1.96 * sqrt(x.fold(0.0, (t, v) => t + pow(v - m, 2))) / rows.length);
  }

  for (final (i, t) in _tried.indexed) {
    final (m, e) = mean(rows.map((r) => r[i]));
    final (d, f) = mean(rows.map((r) => r[i] - r[0]));
    print('${t.$1.padRight(38)} ${m.toStringAsFixed(3)} ± ${e.toStringAsFixed(3)}   more than the first ${d.toStringAsFixed(3)} ± ${f.toStringAsFixed(3)}');
  }
  exit(0);
}
