// SPIKE (throwaway): a small network that scores every move, trained in
// train/net/ on the Teacher's values. Not tested beyond the spike's checks.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../actions.dart';
import '../card.dart';
import '../fast_hand.dart';
import '../game.dart';
import '../known_cards.dart';
import '../opponent_reading.dart';
import '../player.dart';
import '../view.dart';
import 'careful_player.dart';

/// Inputs: six blocks of 52 cards (hand, discard pile, its top, cards the
/// opponent must hold, cards it threw this hand, the card taken this turn),
/// the phase (3), then scores, stock and cards thrown, scaled to about 0–1.
/// Then help the network can't easily work out itself: per hand card the
/// deadwood without it, the unseen cards that would join a meld, and 5 numbers
/// (deadwood now, lowest after a throw, after taking the top card, whether
/// that card joins a meld, how many unseen cards would).
/// Last, the cards the opponent refused by drawing from the stock (52).
/// Then Careful's move (without reading the opponent), the Teacher's base
/// move, as one of the [netOutputs].
const netInputs = 52 * 8 + 3 + 4 + 5 + 52 + netOutputs;

/// Outputs: draw stock, pass, take, then discard, knock and gin per card, big gin.
const netOutputs = 3 + 52 * 3 + 1;

final _careful = CarefulPlayer(readsOpponent: false);

int _card(Card card) => cardsToBits([card]).bitLength - 1;

/// The inputs of the network for [view], with [legal] its legal moves.
Float64List netFeatures(PlayerView view, List<Action> legal) {
  final x = Float64List(netInputs);
  void cards(int block, Iterable<Card> cards) {
    for (final card in cards) {
      x[block * 52 + _card(card)] = 1;
    }
  }

  final threw = [
    for (final (:seat, :action) in view.history)
      if (seat != view.seat)
        if (action case Discard(:final card)) card,
  ];
  cards(0, view.hand);
  cards(1, view.discardPile);
  if (view.discardPile.isNotEmpty) cards(2, [view.discardPile.last]);
  cards(3, knownOpponentCards(view));
  cards(4, threw);
  if (view.takenThisTurn case final card?) cards(5, [card]);
  switch (view.phase) {
    case Phase.upcard:
      x[312] = 1;
    case Phase.draw:
      x[313] = 1;
    case _:
      x[314] = 1;
  }
  x[315] = view.scores[view.seat] / 100;
  x[316] = view.scores[1 - view.seat] / 100;
  x[317] = view.stockCount / 31;
  x[318] = view.history.where((m) => m.action is Discard).length / 30;

  final hand = cardsToBits(view.hand);
  final pile = cardsToBits(view.discardPile);
  var lowest = 999;
  for (var rest = hand; rest != 0; rest &= rest - 1) {
    final card = rest & -rest;
    final deadwood = deadwoodOf(hand & ~card);
    x[319 + card.bitLength - 1] = deadwood / 100;
    if (deadwood < lowest) lowest = deadwood;
  }
  final completing = completingCards(hand) & ~pile;
  var completingCount = 0;
  for (var rest = completing; rest != 0; rest &= rest - 1) {
    x[371 + (rest & -rest).bitLength - 1] = 1;
    completingCount++;
  }
  const at = 423;
  x[at] = deadwoodOf(hand) / 100;
  if (view.hand.length == 11) x[at + 1] = lowest / 100;
  if (view.phase != Phase.discard && view.discardPile.isNotEmpty) {
    final top = cardsToBits([view.discardPile.last]);
    var afterTake = 999;
    for (var rest = hand; rest != 0; rest &= rest - 1) {
      final d = deadwoodOf((hand | top) & ~(rest & -rest));
      if (d < afterTake) afterTake = d;
    }
    x[at + 2] = afterTake / 100;
    x[at + 3] = completingCards(hand) & top != 0 ? 1 : 0;
  }
  x[at + 4] = completingCount / 20;
  for (final turn in opponentTurns(view)) {
    if (turn.refused != 0) x[428 + turn.refused.bitLength - 1] = 1;
  }
  x[480 + netActionIndex(_careful.decideNow(view, legal).action)] = 1;
  return x;
}

/// The output of the network that scores [action].
int netActionIndex(Action action) => switch (action) {
  DrawStock() => 0,
  PassUpcard() => 1,
  TakeDiscard() || TakeUpcard() => 2,
  Discard(:final card) => 3 + _card(card),
  Knock(discard: final card) => 55 + _card(card),
  Gin(discard: final card) => 107 + _card(card),
  BigGin() => 159,
};

/// The layers of a network written by train/net/train_net.py: weights out × in
/// by rows, ReLU between layers.
final class NetWeights {
  NetWeights(this.layers);

  /// Reads the JSON file at [path]: `{"layers": [{"w": [[…]], "b": […]}]}`.
  factory NetWeights.load(String path) {
    final json = jsonDecode(File(path).readAsStringSync()) as Map;
    return NetWeights([
      for (final layer in json['layers'] as List)
        (
          w: Float64List.fromList([
            for (final row in (layer as Map)['w'] as List)
              for (final v in row as List) (v as num).toDouble(),
          ]),
          b: Float64List.fromList([
            for (final v in layer['b'] as List) (v as num).toDouble(),
          ]),
        ),
    ]);
  }

  /// Reads the binary `GNN1` format, little-endian: the 4 ASCII bytes
  /// `GNN1`, a uint32 layer count, then per layer uint32 `outs`, uint32
  /// `ins`, `outs × ins` float32 weights by rows and `outs` float32 biases.
  ///
  /// Throws a [FormatException] on a wrong magic, a wrong length, or layer
  /// sizes that do not chain from [netInputs] to [netOutputs].
  factory NetWeights.fromBytes(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    var at = 0;
    int u32() {
      if (at + 4 > data.lengthInBytes) {
        throw const FormatException('Net weights end too early');
      }
      final v = data.getUint32(at, Endian.little);
      at += 4;
      return v;
    }

    Float64List floats(int n) {
      if (n > (data.lengthInBytes - at) ~/ 4) {
        throw const FormatException('Net weights end too early');
      }
      final out = Float64List(n);
      for (var i = 0; i < n; i++, at += 4) {
        out[i] = data.getFloat32(at, Endian.little);
      }
      return out;
    }

    if (bytes.length < 4 || String.fromCharCodes(bytes, 0, 4) != 'GNN1') {
      throw const FormatException('Net weights do not start with GNN1');
    }
    at = 4;
    final count = u32();
    if (count == 0) throw const FormatException('Net weights have no layers');
    final layers = <({Float64List w, Float64List b})>[];
    var expected = netInputs;
    for (var i = 0; i < count; i++) {
      final outs = u32();
      final ins = u32();
      if (ins != expected) {
        throw FormatException('Layer $i takes $ins inputs, not $expected');
      }
      layers.add((w: floats(outs * ins), b: floats(outs)));
      expected = outs;
    }
    if (expected != netOutputs) {
      throw FormatException(
        'Net weights give $expected outputs, not $netOutputs',
      );
    }
    if (at != data.lengthInBytes) {
      throw FormatException(
        'Net weights have ${data.lengthInBytes - at} bytes left over',
      );
    }
    return NetWeights(layers);
  }

  final List<({Float64List w, Float64List b})> layers;

  Float64List forward(Float64List input) {
    var x = input;
    for (final (i, layer) in layers.indexed) {
      final outs = layer.b.length;
      final ins = x.length;
      final y = Float64List(outs);
      for (var o = 0; o < outs; o++) {
        var sum = layer.b[o];
        final row = o * ins;
        for (var k = 0; k < ins; k++) {
          sum += layer.w[row + k] * x[k];
        }
        y[o] = i < layers.length - 1 ? max(sum, 0) : sum;
      }
      x = y;
    }
    return x;
  }
}

/// Plays the legal move the network scores highest.
final class NetPlayer implements Player {
  NetPlayer(String this.path)
    : _net = _cache.putIfAbsent(path, () => NetWeights.load(path));

  /// Plays with [weights] loaded by the caller, as the app does from its asset.
  NetPlayer.withWeights(NetWeights weights) : path = null, _net = weights;

  // shortcut: weights stay loaded per isolate for its lifetime; fine for runs of games.
  static final _cache = <String, NetWeights>{};

  /// The JSON file the weights came from; null for [NetPlayer.withWeights].
  final String? path;
  final NetWeights _net;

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
}
