// Spike: every decision of games the search plays against itself, for train/net/learn_from_search.py.
// search_games NET GUESSER GAMES FIRST_SEED JOBS OUT_PREFIX [MOST] (env FASTNET: the library; DEALS: other than 60)
// With MOST it plays like `more:60:0:MOST:15` in search_vs.dart, else like `fast:60:1`.
// A record is float32: 640 inputs; per output the chance to win after that move (0 to 1), -1 if legal
// but not played out, -2 if not legal; the output the search chose; the game's seed.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

import 'src/fast_net.dart';
import 'src/net_search.dart';

final _deals = int.parse(Platform.environment['DEALS'] ?? '60');
const _row = netInputs + netOutputs + 2;

typedef _Job = ({int net, int guesser, int games, int first, int job, int jobs, int most, String out, SendPort done});

Future<void> _work(_Job o) async {
  final net = FastNet.at(o.net);
  final guesser = FastNet.at(o.guesser, inputs: guessInputs + 53, outputs: guessOutputs);
  final file = File('${o.out}-${o.job}.bin').openSync(mode: FileMode.write);
  for (var g = o.job; g < o.games; g += o.jobs) {
    final seed = o.first + g;
    final players = [
      for (var seat = 0; seat < 2; seat++) NetSearchPlayer('search', net, deals: _deals, margin: o.most > 0 ? 0 : 1, most: o.most, surely: 1.5, seed: seed * 2 + seat, guesser: guesser),
    ];
    final block = BytesBuilder(copy: false);
    var rows = 0, searched = 0;
    var s = newGame(seed);
    while (s.phase != Phase.gameOver && s.handNo < 200) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final v = viewFor(s, s.turn);
      // Two players can take each other's discards for ever: leave such a game out.
      if (v.history.length > 150) {
        block.clear();
        rows = searched = 0;
        break;
      }
      final legal = [for (final a in legalActions(s)) if (a is! BigGin) a];
      final player = players[s.turn];
      final move = (await player.decide(v, legal)).action;
      if (legal.length > 1) {
        final row = Float32List(_row)..setAll(0, netFeatures(v, legal));
        row.fillRange(netInputs, netInputs + netOutputs, -2);
        for (final a in legal) {
          row[netInputs + netActionIndex(a)] = player.chances[netActionIndex(a)] ?? -1;
        }
        row[_row - 2] = netActionIndex(move).toDouble();
        row[_row - 1] = seed.toDouble();
        block.add(Uint8List.sublistView(row));
        rows++;
        if (player.chances.isNotEmpty) searched++;
      }
      s = apply(s, move);
    }
    file.writeFromSync(block.takeBytes());
    o.done.send((rows, searched));
  }
  file.closeSync();
}

Future<void> _isolated(_Job o) => Isolate.run(() => _work(o));

Future<void> main(List<String> args) async {
  final [net, guesser, gamesText, first, jobsText, out, ...more] = args;
  final games = int.parse(gamesText), jobs = int.parse(jobsText);
  // The seed is stored as float32, exact up to 2^24.
  if (int.parse(first) + games > 1 << 24) throw ArgumentError('seeds must stay below ${1 << 24}');
  final playing = FastNet(NetWeights.load(net)).address;
  final guessing = FastNet(NetWeights.load(guesser, inputs: guessInputs + 53, outputs: guessOutputs), inputs: guessInputs + 53, outputs: guessOutputs).address;
  final port = ReceivePort();
  final watch = Stopwatch()..start();
  var done = 0, rows = 0, searched = 0;
  port.listen((m) {
    final (int r, int s) = m as (int, int);
    done++;
    rows += r;
    searched += s;
    final min = watch.elapsedMilliseconds / 60000;
    if (done % 50 == 0 || done == games) {
      print('$done/$games games, $rows decisions, $searched searched, ${min.toStringAsFixed(1)} min, about ${(min / done * (games - done)).toStringAsFixed(1)} min left');
    }
  });
  await Future.wait([
    for (var j = 0; j < jobs; j++) _isolated((net: playing, guesser: guessing, games: games, first: int.parse(first), job: j, jobs: jobs, most: more.isEmpty ? 0 : int.parse(more.single), out: out, done: port.sendPort)),
  ]);
  port.close();
}
