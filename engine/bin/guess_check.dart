// Does the guessing network work as the search uses it (native dealer)? What it says against what the opponent
// really holds, per opponent style, on new games. guess_check NET GUESSER STYLE GAMES FIRST_SEED JOBS [BRIDGE]
// STYLE: net | careful | greedy | house | search, or the path of another network. Env FASTNET.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/opponent_reading.dart';

import 'gath_vs.dart' show House;
import 'src/fast_net.dart';
import 'src/net_search.dart';
import 'src/own_guess.dart';

const _deals = 200;

/// Per line of the report: [n, said, real], added up over a game.
typedef _Sums = Map<String, List<double>>;

Future<List<_Sums>> _work(List<String> a, int job) async {
  final [net, guesserPath, style, games, first, jobs, ...rest] = a;
  final me = NetPlayer(net);
  final dealer = FastNet(NetWeights.load(guesserPath, inputs: guessInputs + 53, outputs: guessOutputs), inputs: guessInputs + 53, outputs: guessOutputs);
  final slow = OwnGuess(guesserPath, steps: true, seed: job);
  final all = <_Sums>[];
  for (var g = job; g < int.parse(games); g += int.parse(jobs)) {
    final seed = int.parse(first) + g;
    Process? process;
    House? house;
    if (style == 'house') {
      process = await Process.start('${rest.single}/bridge', ['tournament', '$seed']);
      unawaited(process.stderr.forEach(stderr.add));
      house = House(process, StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter())));
    }
    final Player other = house ?? switch (style) {
      'net' => me,
      'careful' => CarefulPlayer(),
      'greedy' => GreedyPlayer(),
      'search' => NetSearchPlayer('search', FastNet(NetWeights.cached(net)), deals: 60, margin: 1, seed: seed, guesser: dealer),
      _ => NetPlayer(style),
    };
    final sums = <String, List<double>>{};
    void add(String k, double said, double real) {
      final s = sums.putIfAbsent(k, () => [0, 0, 0]);
      s[0]++;
      s[1] += said;
      s[2] += real;
    }

    var s = newGame(seed);
    final random = Random(seed);
    var at = 0;
    while (s.phase != Phase.gameOver && s.handNo < 60) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final v = viewFor(s, s.turn);
      if (v.history.length > 150) break;
      final legal = [for (final x in legalActions(s)) if (x is! BigGin) x];
      if (s.turn == 0 && legal.length > 1 && random.nextInt(3) == 0) {
        final known = cardsToBits(knownOpponentCards(v)), unseen = unseenCards(v), real = cardsToBits(s.hands[1]);
        final missing = 10 - bitsToCards(known).length;
        if (known & ~real != 0 || real & ~(known | unseen) != 0) throw StateError('the known cards are wrong');
        if (missing > 0) {
          final (hands, _) = dealer.deal(guessFeatures(v), known: known, unseen: unseen, missing: missing, count: _deals, seed: seed * 1000 + at++);
          List<double> chances(List<int> hands) {
            final p = List.filled(52, 0.0);
            for (final h in hands) {
              for (var r = h; r != 0; r &= r - 1) {
                p[(r & -r).bitLength - 1] += 1 / hands.length;
              }
            }
            return p;
          }

          final p = chances(hands);
          final thrown = v.history.where((m) => m.seat != v.seat && m.action is Discard).length;
          final band = thrown <= 2 ? 'early (0-2 throws)' : thrown <= 5 ? 'middle (3-5)' : thrown <= 9 ? 'late (6-9)' : 'very late (10+)';
          for (final c in bitsToCards(unseen)) {
            final bit = cardsToBits([c]), i = bit.bitLength - 1;
            final held = real & bit != 0 ? 1.0 : 0.0;
            final low = [0, 5, 10, 20, 30, 40, 50, 60, 70, 80, 90].lastWhere((x) => p[i] * 100 >= x - 1e-9);
            add('1 card chance from ${'$low'.padLeft(2)}%', p[i], held);
          }
          final points = [for (final h in hands) deadwoodOf(h)];
          final knock = points.where((x) => x <= 10).length / _deals;
          add('2 deadwood, $band', points.reduce((a, b) => a + b) / _deals, deadwoodOf(real).toDouble());
          add('3 can knock, $band', knock, deadwoodOf(real) <= 10 ? 1 : 0);
          final low = [0, 10, 20, 30, 40, 50, 60, 70, 80].lastWhere((x) => knock * 100 >= x - 1e-9);
          add('4 can knock, said from ${'$low'.padLeft(2)}%', knock, deadwoodOf(real) <= 10 ? 1 : 0);
          double right(int h) => bitsToCards(h & real & ~known).length / missing;
          final r = Random(seed * 1000 + at), turns = opponentTurns(v);
          // Here `said` is the network and `real` the thing it is compared with.
          final ours = hands.fold(0.0, (t, h) => t + right(h)) / _deals;
          add('5 hidden cards right, network / blind guess, $band', ours, missing / bitsToCards(unseen).length);
          add('6 hidden cards right, network / Teacher rule, $band', ours, [for (var i = 0; i < 40; i++) right(imagineHand(known: known, unseen: unseen, turns: turns, random: r))].reduce((a, b) => a + b) / 40);
          if (at % 40 == 1) {
            // Same dealing in Dart: the squared differences, in units of what chance alone gives (1).
            final q = chances(slow.hands(v, _deals));
            for (final c in bitsToCards(unseen)) {
              final i = cardsToBits([c]).bitLength - 1, m = (p[i] + q[i]) / 2;
              if (m > 0.02 && m < 0.98) add('7 Rust dealer against Dart dealer (1 = same)', pow(p[i] - q[i], 2) / (2 * m * (1 - m) / _deals), 1);
            }
          }
        }
      }
      final d = (await (s.turn == 0 ? me : other).decide(v, legal)).action;
      final next = apply(s, d);
      if (house != null && (d is Knock || d is Gin)) house.sawHand(next.lastHand!, 1);
      s = next;
    }
    all.add(sums);
    await process?.stdin.close();
    await process?.exitCode;
  }
  return all;
}

Future<void> main(List<String> a) async {
  final watch = Stopwatch()..start();
  final games = (await Future.wait([for (var j = 0; j < int.parse(a[5]); j++) Isolate.run(() => _work(a, j))])).expand((x) => x).toList();
  print('== against ${a[2]}: ${games.length} games, ${watch.elapsed.inSeconds} s; difference ± 95%, whole games as the unit');
  for (final k in {for (final g in games) ...g.keys}.toList()..sort()) {
    final rows = [for (final g in games) if (g[k] case final r?) r];
    double sum(int i) => rows.fold(0.0, (t, r) => t + r[i]);
    final n = sum(0), diff = (sum(1) - sum(2)) / n;
    final error = 1.96 * sqrt(rows.fold(0.0, (t, r) => t + pow(r[1] - r[2] - diff * r[0], 2))) / n;
    final unit = k[0] == '2' || k[0] == '7' ? 1 : 100;
    String f(double x) => (unit * x).toStringAsFixed(unit == 1 ? 2 : 1).padLeft(6);
    print('${k.padRight(68)} n ${n.round().toString().padLeft(7)}  said ${f(sum(1) / n)}  real ${f(sum(2) / n)}  diff ${f(diff)} ± ${f(error).trim()}');
  }
  exit(0);
}
