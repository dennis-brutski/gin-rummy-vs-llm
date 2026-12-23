// Spike: positions with a guessed opponent hand and how each move played out from there, for train/net/train_second.py.
// second_games NET GUESSER GAMES FIRST_SEED JOBS OUT_PREFIX (env FASTNET). The network plays itself; one move in five
// is a random one of those played out. A record: 1,280 inputs (byte, times 250), 6 moves (uint16, 65535: none),
// their chance to win in this one playout (uint16, times 60,000), the game's seed (int64).
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';

import 'src/fast_net.dart';
import 'src/net_search.dart';

const _row = secondInputs + 24 + 8;

typedef _Job = ({String net, String guesser, int games, int first, int job, int jobs, String out, SendPort done});

Future<void> _work(_Job o) async {
  final net = FastNet(NetWeights.load(o.net));
  final guesser = FastNet(NetWeights.load(o.guesser, inputs: guessInputs + 53, outputs: guessOutputs), inputs: guessInputs + 53, outputs: guessOutputs);
  final file = File('${o.out}-${o.job}.bin').openSync(mode: FileMode.write);
  for (var g = o.job; g < o.games; g += o.jobs) {
    final seed = o.first + g;
    final random = Random(seed);
    var rows = 0;
    final search = NetSearchPlayer('search', net, deals: 8, margin: 1e9, seed: seed, guesser: guesser, record: (mine, start, hands, moves, chances) {
      final own = [for (final v in mine) (v * 250).round().clamp(0, 255)];
      for (final (n, h) in hands.indexed) {
        final row = Uint8List(_row)..setAll(0, own);
        final theirs = opponentFeatures(start, h);
        for (var i = 0; i < netInputs; i++) {
          row[netInputs + i] = (theirs[i] * 250).round().clamp(0, 255);
        }
        final d = ByteData.sublistView(row, secondInputs);
        for (var i = 0; i < 6; i++) {
          d.setUint16(2 * i, i < moves.length ? moves[i] : 65535, Endian.little);
          d.setUint16(12 + 2 * i, i < moves.length ? (chances[i][n] * 60000).round() : 0, Endian.little);
        }
        d.setInt64(24, seed, Endian.little);
        file.writeFromSync(row);
        rows++;
      }
    });
    var s = newGame(seed);
    while (s.phase != Phase.gameOver && s.handNo < 60) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final v = viewFor(s, s.turn);
      if (v.history.length > 150) break;
      final legal = [for (final a in legalActions(s)) if (a is! BigGin) a];
      var move = (await search.decide(v, legal)).action;
      final played = search.chances.keys.toList();
      if (played.isNotEmpty && random.nextInt(5) == 0) {
        final m = played[random.nextInt(played.length)];
        move = legal.firstWhere((a) => netActionIndex(a) == m);
      }
      s = apply(s, move);
    }
    o.done.send(rows);
  }
  file.closeSync();
}

Future<void> _isolated(_Job o) => Isolate.run(() => _work(o));

Future<void> main(List<String> args) async {
  final [net, guesser, gamesText, first, jobsText, out] = args;
  final games = int.parse(gamesText), jobs = int.parse(jobsText);
  final port = ReceivePort();
  final watch = Stopwatch()..start();
  var done = 0, rows = 0;
  port.listen((m) {
    done++;
    rows += m as int;
    final min = watch.elapsedMilliseconds / 60000;
    if (done % 200 == 0 || done == games) {
      print('$done/$games games, $rows positions, ${min.toStringAsFixed(1)} min, about ${(min / done * (games - done)).toStringAsFixed(1)} min left');
    }
  });
  await Future.wait([
    for (var j = 0; j < jobs; j++) _isolated((net: net, guesser: guesser, games: games, first: int.parse(first), job: j, jobs: jobs, out: out, done: port.sendPort)),
  ]);
  port.close();
}
