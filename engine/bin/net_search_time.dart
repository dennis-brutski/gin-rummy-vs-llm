import 'dart:math';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/careful_rules.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/opponent_reading.dart';
import 'src/fast_net.dart';
import 'src/net_search.dart';

void main(List<String> a) {
  final net = NetWeights.load(a[0]);
  final quick = FastNet(net);
  final views = <(PlayerView, List<Action>, GameState)>[];
  for (var seed = 1; seed <= 25; seed++) {
    var s = newGame(seed);
    while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
      final l = legalActions(s), v = viewFor(s, s.turn);
      views.add((v, l, s));
      s = apply(s, NetPlayer.withWeights(net).decideNow(v, l).action);
    }
  }
  void time(String n, void Function(PlayerView, List<Action>, GameState) f) {
    final w = Stopwatch()..start();
    for (final (v, l, s) in views) {
      f(v, l, s);
    }
    print('$n: ${(w.elapsedMicroseconds / views.length).toStringAsFixed(0)} µs');
  }
  FastHand fast(PlayerView v, List<Action> l, GameState s) => FastHand.of(v, l, cardsToBits(s.hands[1 - s.turn]), [for (final c in s.stock) cardsToBits([c])])..order = [for (final c in s.discardPile) cardsToBits([c])];
  final xs = [for (final (v, l, _) in views) netFeatures(v, l)];
  var i = 0;
  for (var k = 0; k < 2; k++) {
    i = 0;
    time('forward', (v, l, s) => quick.forward(xs[i++]));
    time('features', (v, l, s) => fast(v, l, s).features());
    time('deadwood', (v, l, s) => deadwoodOf(cardsToBits(v.hand)));
    time('completing', (v, l, s) => completingCards(cardsToBits(v.hand)));
    time('careful throw', (v, l, s) { if (v.hand.length == 11) carefulThrow(hand: cardsToBits(v.hand), pile: cardsToBits(v.discardPile), thrown: 5); });
    time('imagine', (v, l, s) => imagineHand(known: cardsToBits(knownOpponentCards(v)), unseen: cardsToBits(fullDeck()) & ~(cardsToBits(v.hand) | cardsToBits(v.discardPile) | cardsToBits(knownOpponentCards(v))), turns: opponentTurns(v), random: Random(1)));
    var moves = 0;
    time('playout', (v, l, s) { final h = fast(v, l, s); while (h.points == null) { h.play(h.choose(quick)); if (++moves % 100000 == 0) print('long'); } });
    print('  ${(moves / views.length).toStringAsFixed(1)} moves per playout');
  }
}
