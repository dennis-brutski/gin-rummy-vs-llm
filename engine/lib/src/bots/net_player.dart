// A small network that scores every move, trained in train/net/ on the
// Teacher's values. Its inputs are the same when net_data.dart writes training
// data and when NetPlayer plays: change them only with new weights.
import 'dart:math';
import 'dart:typed_data';

import '../actions.dart';
import '../card.dart';
import '../fast_hand.dart';
import '../game.dart';
import '../net_weights.dart';
import '../player.dart';
import '../seat_knowledge.dart';
import '../view.dart';
import 'careful_player.dart';
import 'net_layout.dart';

final _careful = CarefulPlayer(readsOpponent: false);

int _card(Card card) => cardsToBits([card]).bitLength - 1;

/// The inputs of the network for [view], with [legal] its legal moves, placed
/// as [NetInput] says.
Float64List netFeatures(PlayerView view, List<Action> legal) {
  final seen = SeatKnowledge.of(view);
  return netFeaturesOf(
    hand: seen.hand,
    pile: seen.pile,
    top: seen.top,
    known: seen.opponentHolds,
    threw: seen.opponentThrew,
    refused: seen.opponentRefused,
    taken: seen.taken,
    phase: view.phase,
    mine: view.scores[view.seat],
    theirs: view.scores[1 - view.seat],
    stockCount: view.stockCount,
    thrown: seen.thrown,
    carefulMove: netActionIndex(_careful.actionFor(seen, legal)),
  );
}

/// [netFeatures] on cards as bits (see `fast_hand.dart`), for playouts.
/// [known], [threw] and [refused] are the opponent's [ShownCards], and
/// [carefulMove] is the output ([netActionIndex]) of Careful's move.
Float64List netFeaturesOf({
  required int hand,
  required int pile,
  required int top,
  required int known,
  required int threw,
  required int refused,
  required int taken,
  required Phase phase,
  required int mine,
  required int theirs,
  required int stockCount,
  required int thrown,
  required int carefulMove,
}) {
  final x = Float64List(netInputs);
  void cards(NetBlock block, int bits) => block.setCards(x, bits);

  cards(NetInput.hand, hand);
  cards(NetInput.discardPile, pile);
  cards(NetInput.discardTop, top);
  cards(NetInput.opponentHolds, known);
  cards(NetInput.opponentThrew, threw);
  cards(NetInput.taken, taken);
  final phaseAt = switch (phase) {
    Phase.upcard => 0,
    Phase.draw => 1,
    _ => 2,
  };
  x[NetInput.phase.start + phaseAt] = 1;
  x[NetInput.scores.start] = mine / 100;
  x[NetInput.scores.start + 1] = theirs / 100;
  x[NetInput.stock.start] = stockCount / 31;
  x[NetInput.thrown.start] = thrown / 30;

  var lowest = 999;
  var handCount = 0;
  for (var rest = hand; rest != 0; rest &= rest - 1) {
    final card = rest & -rest;
    final deadwood = deadwoodOf(hand & ~card);
    x[NetInput.deadwoodWithout.start + card.bitLength - 1] = deadwood / 100;
    if (deadwood < lowest) lowest = deadwood;
    handCount++;
  }
  final joining = completingCards(hand);
  final completing = joining & ~pile;
  cards(NetInput.completing, completing);
  var completingCount = 0;
  for (var rest = completing; rest != 0; rest &= rest - 1) {
    completingCount++;
  }
  x[NetInput.deadwood.start] = deadwoodOf(hand) / 100;
  if (handCount == 11) x[NetInput.lowestAfterThrow.start] = lowest / 100;
  if (phase != Phase.discard && top != 0) {
    var afterTake = 999;
    for (var rest = hand; rest != 0; rest &= rest - 1) {
      final d = deadwoodOf((hand | top) & ~(rest & -rest));
      if (d < afterTake) afterTake = d;
    }
    x[NetInput.lowestAfterTake.start] = afterTake / 100;
    x[NetInput.topJoins.start] = joining & top != 0 ? 1 : 0;
  }
  x[NetInput.completingCount.start] = completingCount / 20;
  cards(NetInput.refused, refused);
  x[NetInput.carefulMove.start + carefulMove] = 1;
  return x;
}

/// The output of the network that scores [action], one of [NetOutput].
int netActionIndex(Action action) => switch (action) {
  DrawStock() => NetOutput.drawStock.start,
  PassUpcard() => NetOutput.pass.start,
  TakeDiscard() || TakeUpcard() => NetOutput.take.start,
  Discard(:final card) => NetOutput.discard.start + _card(card),
  Knock(discard: final card) => NetOutput.knock.start + _card(card),
  Gin(discard: final card) => NetOutput.gin.start + _card(card),
  BigGin() => NetOutput.bigGin.start,
};

/// Plays the legal move the network scores highest.
final class NetPlayer implements Player {
  /// Plays with the weights at [path]; throws the [ArgumentError] of
  /// [NetWeights.load] if they don't load.
  NetPlayer(String this.path)
    : _net = _cache.putIfAbsent(path, () => NetWeights.load(path));

  /// Plays with [weights] loaded by the caller, as the app does from its asset.
  NetPlayer.withWeights(NetWeights weights) : path = null, _net = weights;

  /// Weights by path: players of the same file share one copy, loaded once
  /// per isolate and kept for its lifetime, as a run of games needs.
  static final _cache = <String, NetWeights>{};

  /// The JSON file the weights came from; null for [NetPlayer.withWeights].
  final String? path;
  final NetWeights _net;

  /// The weights it plays with; players of the same [path] share them.
  NetWeights get weights => _net;

  @override
  String get name => 'net';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      decideNow(view, legal);

  Decision decideNow(PlayerView view, List<Action> legal) {
    final scores = _net.forward(netFeatures(view, legal));
    var best = legal.first;
    for (final action in legal) {
      if (scores[netActionIndex(action)] > scores[netActionIndex(best)]) {
        best = action;
      }
    }
    return Decision(best);
  }

  /// How likely the network is to choose each of the [legal] moves, by action
  /// id: the softmax of its scores over these moves only, as in self-play.
  /// The chances add up to 1. They are not chances to win.
  Map<String, double> chances(PlayerView view, List<Action> legal) {
    final scores = _net.forward(netFeatures(view, legal));
    double score(Action action) => scores[netActionIndex(action)];
    // Without the highest score subtracted, exp could overflow.
    final highest = legal.map(score).reduce(max);
    final weights = [for (final a in legal) exp(score(a) - highest)];
    final sum = weights.reduce((a, b) => a + b);
    return {for (final (i, a) in legal.indexed) a.id: weights[i] / sum};
  }
}
