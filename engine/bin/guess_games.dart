// Spike: positions with the opponent's real hand, from games of the network against itself.
// guess_games NET GAMES FIRST_SEED JOBS OUT_PREFIX self|mixed|bridge:DIR|contest:DIR:CLASS.
// `mixed` gives each seat a style per game. The last two are outside bots (see search_vs.dart) in seat 1, against the network with a style;
// only what the network sees of them is kept. A record: 1,100 inputs and the 12 of OpponentMemory (byte, times 250),
// the opponent's hidden cards (int64), the game's seed (int64).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'gath_vs.dart' show House;
import 'src/contest_player.dart';
import 'src/fast_net.dart';
import 'src/opponent_memory.dart';
import 'src/styled_player.dart';

const _share = 0.25;

/// 40% the network, 10% each Careful and Greedy, 40% the network with habits.
Player _style(FastNet net, Random r) => switch (r.nextInt(10)) {
  < 4 => StyledPlayer(net),
  4 => CarefulPlayer(),
  5 => GreedyPlayer(),
  _ => StyledPlayer.any(net, r),
};

void _tell(List<OpponentMemory> memory, GameState s) {
  for (var seat = 0; seat < 2; seat++) {
    memory[seat].sawHand(s, seat);
  }
}

Future<int> _work(String weights, int games, int first, int job, int jobs, String out, String styles) async {
  final mixed = styles == 'mixed', outside = styles.contains(':');
  final net = FastNet(NetWeights.load(weights));
  final file = File('$out-$job.bin').openSync(mode: FileMode.write);
  var written = 0, dropped = 0;
  for (var g = job; g < games; g += jobs) {
    final seed = first + g;
    final random = Random(seed);
    final players = [for (var i = 0; i < 2; i++) mixed ? _style(net, random) : StyledPlayer(net)];
    Process? process;
    ContestBot? bot;
    House? house;
    if (outside) {
      players[0] = random.nextBool() ? StyledPlayer(net) : StyledPlayer.any(net, random);
      final [kind, dir, ...name] = styles.split(':');
      if (kind == 'contest') {
        bot = await ContestBot.start(dir, name.single);
        players[1] = ContestPlayer(name.single, bot.ask);
      } else {
        process = await Process.start('$dir/bridge', ['tournament', '$seed']);
        unawaited(process.stderr.forEach(stderr.add));
        players[1] = house = House(process, StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter())));
      }
    }
    final block = BytesBuilder(copy: false);
    final memory = [OpponentMemory(), OpponentMemory()];
    var s = newGame(seed);
    while (s.phase != Phase.gameOver && s.handNo < 200) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      // Two players can take each other's discards for ever: leave such a game out.
      if (viewFor(s, s.turn).history.length > 150) {
        block.clear();
        dropped++;
        break;
      }
      final legal = [for (final a in legalActions(s)) if (a is! BigGin) a];
      if (legal.length == 1) {
        s = apply(s, legal.single);
        if (s.phase == Phase.handOver) _tell(memory, s);
        continue;
      }
      final v = viewFor(s, s.turn);
      if (outside ? s.turn == 0 && random.nextBool() : random.nextDouble() < _share) {
        final x = [...guessFeatures(v), ...memory[s.turn].features()];
        final row = Uint8List(x.length + 16);
        for (var i = 0; i < x.length; i++) {
          row[i] = (x[i] * 250).round().clamp(0, 255);
        }
        final hidden = cardsToBits(s.hands[1 - s.turn]) & ~cardsToBits(knownOpponentCards(v));
        ByteData.sublistView(row)
          ..setInt64(x.length, hidden, Endian.little)
          ..setInt64(x.length + 8, seed, Endian.little);
        block.add(row);
      }
      final Action action;
      try {
        action = (await players[s.turn].decide(v, legal).timeout(const Duration(minutes: 1))).action;
      } on TimeoutException {
        // A bot in an endless loop (Florida has one): leave the game out.
        bot?.kill();
        process?.kill(ProcessSignal.sigkill);
        block.clear();
        dropped++;
        break;
      }
      s = apply(s, action);
      if (s.phase == Phase.handOver) _tell(memory, s);
      if (action is Knock || action is Gin) house?.sawHand(s.lastHand!, 1);
    }
    await bot?.stop();
    await process?.stdin.close();
    await process?.exitCode;
    written += block.length ~/ (guessInputs + memoryInputs + 16);
    file.writeFromSync(block.takeBytes());
  }
  file.closeSync();
  if (dropped > 0) print('job $job: $dropped endless games left out');
  return written;
}

Future<void> main(List<String> args) async {
  final [net, games, first, jobs, out, styles] = args;
  final n = int.parse(jobs), g = int.parse(games), f = int.parse(first);
  final watch = Stopwatch()..start();
  final counts = await Future.wait([for (var j = 0; j < n; j++) Isolate.run(() => _work(net, g, f, j, n, out, styles))]);
  print('$g games, ${counts.reduce((a, b) => a + b)} positions, ${watch.elapsed.inSeconds} s');
}
