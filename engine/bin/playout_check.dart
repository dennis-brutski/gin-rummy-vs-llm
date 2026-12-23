// Proves native/playout.rs against FastHand: the same moves and points for every playout from positions of
// real games, with random opponent hands. playout_check NET SECONDS FIRST_SEED
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'src/fast_net.dart';
import 'src/net_search.dart';

void main(List<String> args) {
  final net = FastNet(NetWeights.load(args[0]));
  final r = Random(5);
  var playouts = 0, knocks = 0, capped = 0;
  final dart = Stopwatch(), rust = Stopwatch();
  final watch = Stopwatch()..start();
  bool more() => watch.elapsed.inSeconds < int.parse(args[1]);
  for (var seed = int.parse(args[2]); more(); seed++) {
    var s = newGame(seed);
    while (s.phase != Phase.gameOver && more()) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final legal = [for (final a in legalActions(s)) if (a is! BigGin) a];
      final v = viewFor(s, s.turn);
      final known = cardsToBits(knownOpponentCards(v));
      final unseen = unseenCards(v);
      final hands = <int>[], stocks = <int>[], perDeal = <List<int>>[];
      for (var n = 0; n < 3; n++) {
        final cards = [for (var x = unseen; x != 0; x &= x - 1) x & -x]..shuffle(r);
        final missing = cards.length - v.stockCount;
        hands.add(cards.take(missing).fold(known, (a, b) => a | b));
        perDeal.add(cards.sublist(missing));
        stocks.addAll(perDeal.last);
      }
      // All moves, also bad ones: they lead to unusual hands.
      final moves = [for (final a in legal) netActionIndex(a)];
      final order = [for (final c in v.discardPile) cardsToBits([c])];
      final start = FastHand.of(v, legal, hands[0], perDeal[0])..order = order;
      final own = [for (final _ in moves) r.nextBool() ? 0 : 10], theirs = [for (final _ in hands) r.nextBool() ? 0 : 10];
      rust.start();
      final got = net.playOut(start.state(), hands, stocks, moves, [...own, ...theirs]);
      rust.stop();
      for (var d = 0; d < hands.length; d++) {
        for (var k = 0; k < moves.length; k++) {
          final h = FastHand.of(v, legal, hands[d], perDeal[d])..order = List.of(order)
            ..knockAt = v.seat == 0 ? [own[k], theirs[d]] : [theirs[d], own[k]];
          dart.start();
          var trace = 0, m = moves[k];
          // Rust ends a playout after 301 moves as a draw.
          for (var n = 0; ; n++) {
            h.play(m);
            trace = (trace * 163 + m + 1) % 1000000007;
            if (h.points == null && n >= 300) {
              h.points = 0;
              capped++;
            }
            if (h.points != null) break;
            m = h.choose(net);
          }
          dart.stop();
          final points = v.seat == 0 ? h.points! : -h.points!;
          final at = 2 * (d * moves.length + k);
          if (got[at] != points || got[at + 1] != trace) {
            throw StateError('seed $seed move ${v.history.length} deal $d ${legal[k].id}: rust ${got[at]} ${got[at + 1]}, dart $points $trace');
          }
          playouts++;
          if (m >= 55 && m < 107) knocks++;
        }
      }
      final best = FastHand.of(v, legal, hands[0], perDeal[0])..order = order;
      final m = best.choose(net);
      s = apply(s, r.nextInt(4) == 0 ? legal[r.nextInt(legal.length)] : legal.firstWhere((a) => netActionIndex(a) == m));
    }
  }
  print('the same in $playouts playouts, $knocks ended by a knock, $capped at the limit; per playout Dart ${dart.elapsedMicroseconds ~/ playouts} µs, Rust ${rust.elapsedMicroseconds ~/ playouts} µs');
}
