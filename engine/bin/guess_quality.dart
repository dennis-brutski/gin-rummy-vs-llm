// How close imagined opponent hands are to the real ones, in games of the network against itself.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/hand_guess.dart' show HandDealer;
import 'gath_vs.dart' show House;
import 'src/own_guess.dart';

Future<void> main(List<String> a) async {
  final player = NetPlayer(a[1]);
  final p = await Process.start('${a[0]}/worlds', ['1']);
  final his = House(p, StreamIterator(p.stdout.transform(utf8.decoder).transform(const LineSplitter())));
  final ours = NetWeights.load(a[3], inputs: guessInputs, outputs: guessOutputs);
  final guessers = {for (final k in ['once', 'steps']) k: OwnGuess('${a[4]}/$k.json', steps: k == 'steps', seed: 1)};
  const n = 40;
  final sums = <String, List<double>>{};
  void add(String k, List<double> v) {
    final s = sums.putIfAbsent(k, () => List.filled(v.length + 1, 0));
    for (final (i, x) in v.indexed) {
      s[i] += x;
    }
    s.last++;
  }
  for (var seed = 1; seed <= int.parse(a[2]); seed++) {
    var s = newGame(seed);
    while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
      final legal = legalActions(s), v = viewFor(s, s.turn);
      if (s.phase == Phase.discard) {
        final own = v.history.where((m) => m.seat != v.seat && m.action is Discard).length;
        final real = cardsToBits(s.hands[1 - s.turn]), known = cardsToBits(knownOpponentCards(v));
        final unseen = cardsToBits(fullDeck()) & ~(cardsToBits(v.hand) | cardsToBits(v.discardPile) | known);
        final band = own <= 2 ? 'turns 0-2' : own <= 5 ? 'turns 3-5' : 'turns 6+ ';
        List<double> score(int h) => [bitsToCards(h & real & ~known).length / max(1, 10 - bitsToCards(known).length), deadwoodOf(h).toDouble(), deadwoodOf(h) <= 10 ? 1 : 0];
        add('$band real hand', score(real));
        final r = Random(seed * 1000 + v.history.length);
        final dealer = HandDealer(known: known, unseen: unseen, outputs: ours.forward(guessFeatures(v)));
        for (var i = 0; i < n; i++) {
          add('$band our net  ', score(dealer.deal(r)));
        }
        for (final MapEntry(key: k, value: g) in guessers.entries) {
          for (final h in g.hands(v, n)) {
            add('$band new ${k.padRight(5)}', score(h));
          }
        }
        final ws = await his.worlds(v, legal, n);
        final total = ws.fold(0.0, (t, w) => t + w.weight);
        final m = List.filled(3, 0.0);
        for (final w in ws) {
          for (final (i, x) in score(w.hand).indexed) {
            m[i] += x * w.weight / total;
          }
        }
        add('$band his guess', m);
      }
      s = apply(s, player.decideNow(v, legal).action);
    }
  }
  for (final k in sums.keys.toList()..sort()) {
    final s = sums[k]!;
    print('$k: unknown cards right ${(100 * s[0] / s.last).toStringAsFixed(1)}%, deadwood ${(s[1] / s.last).toStringAsFixed(1)}, could knock ${(100 * s[2] / s.last).toStringAsFixed(1)}%');
  }
  await p.stdin.close();
  exit(0);
}
