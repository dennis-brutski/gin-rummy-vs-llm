// Does HoldsBack repair the guesses, as search_vs uses it? On games recorded with RECORD, of the first player whose name starts with
// `more` against any other; no games are played. style_check GUESSER GAMES.jsonl.. (env FASTNET). Each file: one opponent, learned in order.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'src/net_search.dart';
import 'src/opponent_memory.dart';

const _count = 200;

void main(List<String> args) {
  final guesser = loadGuesser(args.first);
  for (final path in args.skip(1)) {
    final sums = [for (var i = 0; i < 2; i++) <double>[0, 0, 0]]; // from own turn 7: expected before, after; surprise saved
    var n = 0, real = 0, squares = 0.0;
    final style = HoldsBack();
    for (final line in File(path).readAsLinesSync()) {
      final g = jsonDecode(line) as Map<String, dynamic>;
      final me = (g['players'] as List).indexWhere((p) => '$p'.startsWith('more'));
      final player = NetSearchPlayer('check', guesser, deals: 2, margin: 0, seed: 1, guesser: guesser, style: style);
      var s = newGame(g['seed'] as int), saved = 0.0;
      for (final m in g['moves'] as List) {
        final legal = legalActions(s), action = legal.firstWhere((a) => a.id == m[0]);
        if (s.turn == me) {
          final v = viewFor(s, me);
          player.saw(v);
          if (ownTurn(v) >= 7 && v.phase == Phase.discard) {
            final known = cardsToBits(knownOpponentCards(v));
            final unseen = cardsToBits(fullDeck()) & ~(cardsToBits(v.hand) | cardsToBits(v.discardPile) | known);
            final could = deadwoodOf(cardsToBits(s.hands[1 - me])) <= 10;
            double surprise(int i, double number) {
              final (hands, _) = dealFor(v, guesser, known: known, unseen: unseen, count: _count, seed: v.history.length, holdsBack: number);
              final p = (hands.where((h) => deadwoodOf(h) <= 10).length / _count).clamp(.01, .99);
              sums[i][0] += p;
              return -log(could ? p : 1 - p);
            }

            saved += surprise(0, 0) - surprise(1, style.number);
            n++;
            if (could) real++;
          }
        }
        s = apply(s, action);
        if (s.phase == Phase.handOver || s.phase == Phase.gameOver) player.sawHand(s, me);
        if (s.phase == Phase.handOver) s = nextHand(s);
      }
      sums[0][2] += saved;
      squares += saved * saved;
    }
    String p(double x) => '${(100 * x / n).toStringAsFixed(1)}%';
    print('$path: $n decisions from own turn 7; the opponent could knock ${p(real.toDouble())}, expected before ${p(sums[0][0])}, with the correction ${p(sums[1][0])}; '
        'surprise saved ${(1000 * sums[0][2] / n).toStringAsFixed(1)} ± ${(1960 * sqrt(squares) / n).toStringAsFixed(1)} thousandths; number at the end ${style.number.toStringAsFixed(2)}');
  }
}
