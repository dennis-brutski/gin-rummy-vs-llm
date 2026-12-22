// Spike: the network with a person's habits, for training the guessing network on more than one style.
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';

import 'fast_net.dart';

final class StyledPlayer implements Player {
  StyledPlayer(this._net, {this.keepFrom = 14, this.keepNeighbours = false, this.knockAt = 10, this.random});

  /// Habits drawn at random.
  factory StyledPlayer.any(FastNet net, Random r) => StyledPlayer(
    net,
    keepFrom: [14, 10, 10, 11, 7][r.nextInt(5)],
    keepNeighbours: r.nextInt(3) == 0,
    knockAt: [10, 10, 5, 0][r.nextInt(4)],
    random: r.nextInt(3) == 0 ? r : null,
  );

  final FastNet _net;

  /// Cards of this rank or higher (13 is a king, 14 is never) stay while they have a partner.
  final int keepFrom;

  /// Whether a card of the same suit, one or two ranks away, is a partner too.
  final bool keepNeighbours;

  /// Knocks only with this many points or fewer.
  final int knockAt;

  /// Draws moves by the network's chances; null for its best move.
  final Random? random;

  @override
  String get name => 'styled';

  bool _keeps(Card c, List<Card> hand) =>
      c.rank >= keepFrom &&
      hand.any((o) => o != c && (o.rank == c.rank || keepNeighbours && o.suit == c.suit && (o.rank - c.rank).abs() <= 2));

  @override
  Future<Decision> decide(PlayerView v, List<Action> all) async {
    final legal = [for (final a in all) if (a is! BigGin) a];
    if (legal.length == 1) return Decision(legal.single);
    bool fits(Action a) => switch (a) {
      Discard(:final card) => !_keeps(card, v.hand),
      Knock(:final discard) => deadwoodOf(cardsToBits(v.hand) & ~cardsToBits([discard])) <= knockAt,
      _ => true,
    };
    var moves = [for (final a in legal) if (fits(a)) a];
    if (moves.isEmpty) moves = [for (final a in legal) if (a is! Knock) a];
    final y = _net.forward(netFeatures(v, legal));
    double score(Action a) => y[netActionIndex(a)];
    final best = moves.reduce((a, b) => score(b) > score(a) ? b : a);
    final r = random;
    if (r == null) return Decision(best);
    final odds = [for (final a in moves) exp(score(a) - score(best))];
    var at = r.nextDouble() * odds.reduce((a, b) => a + b);
    for (final (i, a) in moves.indexed) {
      if ((at -= odds[i]) < 0) return Decision(a);
    }
    return Decision(best);
  }
}
