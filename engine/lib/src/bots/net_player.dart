// A small network that scores every move, trained in train/net/ on the
// Teacher's values. Its inputs are the same when net_data.dart writes training
// data and when NetPlayer plays: change them only with new weights.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../actions.dart';
import '../card.dart';
import '../fast_hand.dart';
import '../game.dart';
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

/// What the moves of a hand have shown, by seat, as bits: the cards it must
/// hold, all it has thrown, and those it refused by drawing from the stock.
typedef ShownCards = ({List<int> known, List<int> threw, List<int> refused});

/// The [ShownCards] after [history], the moves of one hand.
ShownCards shownCards(List<({int seat, Action action})> history) {
  final known = [0, 0];
  final threw = [0, 0];
  final refused = [0, 0];
  // The card the previous move threw, so the one on offer.
  var offered = 0;
  for (final (:seat, :action) in history) {
    var thrown = 0;
    switch (action) {
      case TakeUpcard(:final card) || TakeDiscard(:final card):
        known[seat] |= cardsToBits([card]);
      case DrawStock():
        refused[seat] |= offered;
      case Discard(:final card):
        thrown = cardsToBits([card]);
        known[seat] &= ~thrown;
        threw[seat] |= thrown;
      case PassUpcard() || Knock() || Gin() || BigGin():
        break;
    }
    offered = thrown;
  }
  return (known: known, threw: threw, refused: refused);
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
  void cards(int start, int bits) {
    for (var rest = bits; rest != 0; rest &= rest - 1) {
      x[start + (rest & -rest).bitLength - 1] = 1;
    }
  }

  cards(0, hand);
  cards(52, pile);
  cards(104, top);
  cards(156, known);
  cards(208, threw);
  cards(260, taken);
  x[switch (phase) {
        Phase.upcard => 312,
        Phase.draw => 313,
        _ => 314,
      }] =
      1;
  x[315] = mine / 100;
  x[316] = theirs / 100;
  x[317] = stockCount / 31;
  x[318] = thrown / 30;

  var lowest = 999;
  var handCount = 0;
  for (var rest = hand; rest != 0; rest &= rest - 1) {
    final card = rest & -rest;
    final deadwood = deadwoodOf(hand & ~card);
    x[319 + card.bitLength - 1] = deadwood / 100;
    if (deadwood < lowest) lowest = deadwood;
    handCount++;
  }
  final completing = completingCards(hand) & ~pile;
  var completingCount = 0;
  for (var rest = completing; rest != 0; rest &= rest - 1) {
    completingCount++;
  }
  cards(371, completing);
  const at = 423;
  x[at] = deadwoodOf(hand) / 100;
  if (handCount == 11) x[at + 1] = lowest / 100;
  if (phase != Phase.discard && top != 0) {
    var afterTake = 999;
    for (var rest = hand; rest != 0; rest &= rest - 1) {
      final d = deadwoodOf((hand | top) & ~(rest & -rest));
      if (d < afterTake) afterTake = d;
    }
    x[at + 2] = afterTake / 100;
    x[at + 3] = completingCards(hand) & top != 0 ? 1 : 0;
  }
  x[at + 4] = completingCount / 20;
  cards(428, refused);
  x[480 + carefulMove] = 1;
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

  /// [NetWeights.load], but players of the same file share one copy, loaded
  /// once per isolate and kept for its lifetime, as a run of games needs.
  factory NetWeights.cached(String path) =>
      _cache.putIfAbsent(path, () => NetWeights.load(path));

  static final _cache = <String, NetWeights>{};

  final List<({Float64List w, Float64List b})> layers;

  /// [layers] for [forward]: float32, by columns, so that an input of 0 skips
  /// its whole column, and each column is whole groups of four.
  late final _columns = [
    for (final (:w, :b) in layers)
      () {
        final outs = b.length;
        final ins = w.length ~/ outs;
        final width = (outs + 3) ~/ 4 * 4;
        final columns = Float32List(ins * width);
        for (var o = 0; o < outs; o++) {
          for (var k = 0; k < ins; k++) {
            columns[k * width + o] = w[o * ins + k];
          }
        }
        return (
          w: columns.buffer.asFloat32x4List(),
          b: (Float32List(width)..setAll(0, b)).buffer.asFloat32x4List(),
        );
      }(),
  ];

  /// The outputs for [input]: each layer's weights times its input plus its
  /// biases, through a ReLU except after the last layer. In float32, as
  /// trained.
  List<double> forward(Float64List input) {
    List<double> x = input;
    final zero = Float32x4.zero();
    for (final (i, (:w, :b)) in _columns.indexed) {
      final groups = b.length;
      final y = Float32x4List.fromList(b);
      for (var k = 0; k < x.length; k++) {
        final v = x[k];
        if (v == 0) continue;
        final times = Float32x4.splat(v);
        final column = k * groups;
        for (var o = 0; o < groups; o++) {
          y[o] += w[column + o] * times;
        }
      }
      if (i < layers.length - 1) {
        for (var o = 0; o < groups; o++) {
          y[o] = y[o].max(zero);
        }
      }
      x = y.buffer.asFloat32List(0, layers[i].b.length);
    }
    return x;
  }
}

/// Plays the legal move the network scores highest.
final class NetPlayer implements Player {
  /// Plays with the weights at [path]; throws the [ArgumentError] of
  /// [NetWeights.load] if they don't load.
  NetPlayer(String this.path) : _net = NetWeights.cached(path);

  /// Plays with [weights] loaded by the caller, as the app does from its asset.
  NetPlayer.withWeights(NetWeights weights) : path = null, _net = weights;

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
