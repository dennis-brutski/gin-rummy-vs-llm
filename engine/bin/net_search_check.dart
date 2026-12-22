// Plays real games with the network and checks that FastHand sees and does exactly the same.
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'src/fast_net.dart';
import 'src/net_search.dart';

void main(List<String> args) {
  final net = NetWeights.load(args[0]);
  final quick = FastNet(net);
  final player = NetPlayer.withWeights(net);
  var decisions = 0, hands = 0;
  final watch = Stopwatch();
  for (var seed = 1; seed <= int.parse(args[1]); seed++) {
    var s = newGame(seed);
    while (s.phase != Phase.gameOver) {
      FastHand? fast;
      while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
        final legal = [for (final a in legalActions(s)) if (a is! BigGin) a];
        final view = viewFor(s, s.turn);
        fast ??= FastHand.of(view, legal, cardsToBits(s.hands[1 - s.turn]), [for (final c in s.stock) cardsToBits([c])])
          ..order = [for (final c in s.discardPile) cardsToBits([c])];
        // Every few moves start again from the view, as a search does.
        if (decisions % 7 == 0) {
          fast = FastHand.of(view, legal, cardsToBits(s.hands[1 - s.turn]), [for (final c in s.stock) cardsToBits([c])])
            ..order = [for (final c in s.discardPile) cardsToBits([c])];
        }
        final a = netFeatures(view, legalActions(s)), b = fast.features();
        for (var i = 0; i < a.length; i++) {
          if (a[i] != b[i]) throw StateError('seed $seed hand ${s.handNo} move ${s.history.length} input $i: ${a[i]} != ${b[i]}');
        }
        final slow = net.forward(a), sure = quick.forward(a);
        for (var i = 0; i < slow.length; i++) {
          if (slow[i] != sure[i]) throw StateError('output $i: ${slow[i]} != ${sure[i]}');
        }
        var action = player.decideNow(view, legalActions(s)).action;
        watch.start();
        final move = fast.choose(quick);
        watch.stop();
        if (action is BigGin) action = legal.whereType<Gin>().firstWhere((g) => netActionIndex(g) == move);
        if (netActionIndex(action) != move) throw StateError('seed $seed: ${action.id} is not $move');
        fast.play(move);
        s = apply(s, action);
        decisions++;
      }
      final r = s.lastHand!;
      final points = r.winner == null ? 0 : r.winner == 0 ? r.points : -r.points;
      if (fast!.points != points) throw StateError('seed $seed hand ${s.handNo}: ${fast.points} points, not $points');
      hands++;
      if (s.phase == Phase.handOver) s = nextHand(s);
    }
  }
  print('same in $decisions decisions and $hands hands; ${(watch.elapsedMicroseconds / decisions).round()} µs per move');
}
