// A small network that scores every move, trained in train/net/ on the
// Teacher's values. Its inputs are the same when net_data.dart writes training
// data and when NetPlayer plays: change them only with new weights.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../actions.dart';
import '../card.dart';
import '../fast_hand.dart';
import '../game.dart';
import '../known_cards.dart';
import '../player.dart';
import '../view.dart';
import 'careful_player.dart';
import 'net_layout.dart';

final _careful = CarefulPlayer(readsOpponent: false);

int _card(Card card) => cardsToBits([card]).bitLength - 1;

/// The inputs of the network for [view], with [legal] its legal moves, placed
/// as [NetInput] says.
Float64List netFeatures(PlayerView view, List<Action> legal) {
  final (:known, :threw, :refused) = shownCards(view.history);
  final opponent = 1 - view.seat;
  return netFeaturesOf(
    hand: cardsToBits(view.hand),
    pile: cardsToBits(view.discardPile),
    top: view.discardPile.isEmpty ? 0 : cardsToBits([view.discardPile.last]),
    known: known[opponent],
    threw: threw[opponent],
    refused: refused[opponent],
    taken: view.takenThisTurn == null ? 0 : cardsToBits([view.takenThisTurn!]),
    phase: view.phase,
    mine: view.scores[view.seat],
    theirs: view.scores[opponent],
    stockCount: view.stockCount,
    thrown: view.history.where((m) => m.action is Discard).length,
    carefulMove: netActionIndex(_careful.decideNow(view, legal).action),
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
  void cards(NetBlock block, int bits) {
    for (var rest = bits; rest != 0; rest &= rest - 1) {
      x[block.start + (rest & -rest).bitLength - 1] = 1;
    }
  }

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

/// The layers of a network written by train/net/train_net.py, with ReLU
/// between layers.
final class NetWeights {
  /// Takes each layer's weights out × in by rows, as the files have them.
  NetWeights(List<({Float64List w, Float64List b})> layers)
    : layers = [
        for (final (:w, :b) in layers) (w: _byInput(w, b.length), b: b),
      ];

  /// Reads the JSON file at [path]: `{"layers": [{"w": [[…]], "b": […]}]}`,
  /// a network from [inputs] to [outputs] numbers.
  ///
  /// Throws an [ArgumentError] that names [path] if the file can't be read,
  /// is not such JSON, or its layer sizes do not fit each other, [inputs] or
  /// [outputs].
  factory NetWeights.load(
    String path, {
    int inputs = netInputs,
    int outputs = netOutputs,
  }) {
    Never refuse(String why) => throw ArgumentError.value(
      path,
      'path',
      'not the weights of a network from $inputs to $outputs numbers: $why',
    );
    final Object? json;
    try {
      json = jsonDecode(File(path).readAsStringSync());
    } on FileSystemException catch (e) {
      refuse(e.osError?.message ?? e.message);
    } on FormatException catch (e) {
      refuse('not JSON (${e.message})');
    }
    if (json case {'layers': final List<Object?> list} when list.isNotEmpty) {
      final read = <({Float64List w, Float64List b})>[];
      var ins = inputs;
      for (final (n, layer) in list.indexed) {
        final (w, b) =
            _layer(layer, ins) ??
            refuse('layer ${n + 1} is not rows of $ins numbers, one per bias');
        read.add((w: w, b: b));
        ins = b.length;
      }
      if (ins != outputs) refuse('the last layer has $ins outputs');
      return NetWeights(read);
    }
    refuse('no list of layers');
  }

  /// Reads the binary `GNN1` format, little-endian: the 4 ASCII bytes
  /// `GNN1`, a uint32 layer count, then per layer uint32 `outs`, uint32
  /// `ins`, `outs × ins` float32 weights by rows and `outs` float32 biases.
  ///
  /// Throws a [FormatException] on a wrong magic, a wrong length, or layer
  /// sizes that do not chain from [inputs] to [outputs].
  factory NetWeights.fromBytes(
    Uint8List bytes, {
    int inputs = netInputs,
    int outputs = netOutputs,
  }) {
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
    var expected = inputs;
    for (var i = 0; i < count; i++) {
      final outs = u32();
      final ins = u32();
      if (ins != expected) {
        throw FormatException('Layer $i takes $ins inputs, not $expected');
      }
      layers.add((w: floats(outs * ins), b: floats(outs)));
      expected = outs;
    }
    if (expected != outputs) {
      throw FormatException('Net weights give $expected outputs, not $outputs');
    }
    if (at != data.lengthInBytes) {
      throw FormatException(
        'Net weights have ${data.lengthInBytes - at} bytes left over',
      );
    }
    return NetWeights(layers);
  }

  /// Each layer's weights in × out: all of an input's weights together, so
  /// that [forward] never reads those of an input that is 0. Single precision,
  /// as trained: half the memory, which is what holds several cores back.
  final List<({Float32List w, Float64List b})> layers;

  static Float32List _byInput(Float64List w, int outs) {
    final ins = w.length ~/ outs;
    final turned = Float32List(w.length);
    for (var o = 0; o < outs; o++) {
      for (var k = 0; k < ins; k++) {
        turned[k * outs + o] = w[o * ins + k];
      }
    }
    return turned;
  }

  /// The outputs for [input]: each layer's weights times its input plus its
  /// biases, through a ReLU except after the last layer.
  Float64List forward(Float64List input) {
    var x = input;
    // A plain loop: unpacking `layers.indexed` in a pattern made the compiled
    // code five times slower.
    for (var i = 0; i < layers.length; i++) {
      final w = layers[i].w;
      final y = Float64List.fromList(layers[i].b);
      final outs = y.length;
      for (var k = 0; k < x.length; k++) {
        final value = x[k];
        // Most inputs are 0 and add nothing.
        if (value == 0) continue;
        final from = k * outs;
        for (var o = 0; o < outs; o++) {
          y[o] += w[from + o] * value;
        }
      }
      if (i < layers.length - 1) {
        for (var o = 0; o < outs; o++) {
          y[o] = max(y[o], 0);
        }
      }
      x = y;
    }
    return x;
  }
}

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

/// The weights and biases of [layer], a layer with [ins] inputs: as many
/// rows of [ins] numbers as biases. Null if it is not.
(Float64List, Float64List)? _layer(Object? layer, int ins) {
  if (layer case {'w': final List<Object?> rows, 'b': final List<Object?> b}
      when rows.isNotEmpty && rows.length == b.length) {
    final w = Float64List(rows.length * ins);
    for (final (o, row) in rows.indexed) {
      if (row is! List<Object?> || row.length != ins) return null;
      for (final (k, v) in row.indexed) {
        if (v is! num) return null;
        w[o * ins + k] = v.toDouble();
      }
    }
    if (b.any((v) => v is! num)) return null;
    return (
      w,
      Float64List.fromList([for (final v in b) (v! as num).toDouble()]),
    );
  }
  return null;
}
