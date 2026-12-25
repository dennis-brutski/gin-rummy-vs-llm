// Spike: the network with search. It deals likely opponent hands, plays its best moves out with
// the network in both seats and takes the best by chance to win the game.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/careful_rules.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/opponent_reading.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'fast_net.dart';
import 'opponent_memory.dart';

/// Turns points into the chance to win the game: Careful's table, or the one in env WIN_TABLE (from win_table.dart).
final WinChances winTable = switch (Platform.environment['WIN_TABLE']) {
  final path? => readWinTable(path),
  _ => WinChances.careful,
};

WinChances readWinTable(String path) => WinChances({
  for (final MapEntry(:key, :value) in (jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>).entries) int.parse(key): value as int,
});

const _moveOfCareful = {CarefulMove.discard: 3, CarefulMove.knock: 55, CarefulMove.gin: 107};

/// A hand on bits, with all the network needs to see. No legality checks.
final class FastHand {
  FastHand({
    required this.turn, required this.phase, required this.forced, required this.hands, required this.stock,
    required this.stockCount, required this.pile, required this.top, required this.known, required this.threw,
    required this.refused, required this.offered, required this.taken, required this.thrown, required this.scores,
    required this.passes,
  });

  factory FastHand.of(PlayerView v, List<Action> legal, int opponent, List<int> stock) {
    final shown = shownCards(v.history);
    final last = v.history.lastOrNull?.action;
    final hand = cardsToBits(v.hand);
    return FastHand(
      turn: v.seat, phase: v.phase, forced: v.phase == Phase.draw && legal.length == 1,
      hands: v.seat == 0 ? [hand, opponent] : [opponent, hand], stock: stock, stockCount: stock.length,
      pile: cardsToBits(v.discardPile), top: v.discardPile.isEmpty ? 0 : cardsToBits([v.discardPile.last]),
      known: List.of(shown.known), threw: List.of(shown.threw), refused: List.of(shown.refused),
      offered: last is Discard ? cardsToBits([last.card]) : 0,
      taken: v.takenThisTurn == null ? 0 : cardsToBits([v.takenThisTurn!]),
      thrown: v.history.where((m) => m.action is Discard).length, scores: v.scores,
      passes: v.history.where((m) => m.action is PassUpcard).length,
    );
  }

  int turn;
  Phase phase;
  bool forced;
  final List<int> hands;
  final List<int> stock;
  int stockCount;
  int pile, top;
  final List<int> known, threw, refused;
  int offered, taken, thrown, passes;
  final List<int> scores;

  /// Per seat, the most points it knocks with: 10, or 0 to wait for gin until its last turn.
  List<int> knockAt = const [10, 10];

  /// Points for seat 0 once the hand is over.
  int? points;

  FastHand copy() => FastHand(
    turn: turn, phase: phase, forced: forced, hands: List.of(hands), stock: stock, stockCount: stockCount, pile: pile,
    top: top, known: List.of(known), threw: List.of(threw), refused: List.of(refused), offered: offered, taken: taken,
    thrown: thrown, scores: scores, passes: passes,
  );

  List<double> features() => netFeaturesOf(
    hand: hands[turn], pile: pile, top: top, known: known[1 - turn], threw: threw[1 - turn], refused: refused[1 - turn],
    taken: taken, phase: phase, mine: scores[turn], theirs: scores[1 - turn], stockCount: stockCount, thrown: thrown,
    carefulMove: _careful(),
  );

  int _careful() {
    if (phase == Phase.discard) {
      final (:move, :card) = carefulThrow(
        hand: hands[turn], pile: pile, thrown: thrown, taken: taken, options: const CarefulOptions(), highestScore: scores.reduce(max),
      );
      return move == CarefulMove.bigGin ? 159 : _moveOfCareful[move]! + card.bitLength - 1;
    }
    if (!forced && carefulTakes(hands[turn], top)) return 2;
    return phase == Phase.upcard ? 1 : 0;
  }

  /// The network's move, as an output index; big gin counts as gin.
  int choose(FastNet net) {
    if (forced) return 0;
    final y = net.forward(netFeaturesOf(
      hand: hands[turn], pile: pile, top: top, known: known[1 - turn], threw: threw[1 - turn], refused: refused[1 - turn],
      taken: taken, phase: phase, mine: scores[turn], theirs: scores[1 - turn], stockCount: stockCount, thrown: thrown,
      carefulMove: _careful(),
    ));
    if (phase != Phase.discard) return phase == Phase.upcard ? (y[2] > y[1] ? 2 : 1) : (y[2] > y[0] ? 2 : 0);
    final most = stockCount <= 3 ? 10 : knockAt[turn];
    var best = -1;
    var value = double.negativeInfinity;
    void offer(int move) {
      if (y[move] > value) {
        value = y[move];
        best = move;
      }
    }
    var gin = -1;
    for (var rest = hands[turn] & ~taken; rest != 0; rest &= rest - 1) {
      final bit = rest & -rest;
      final i = bit.bitLength - 1;
      final d = deadwoodOf(hands[turn] & ~bit);
      offer(3 + i);
      if (d == 0) {
        gin = 107 + i;
        offer(gin);
      } else if (d <= most) {
        offer(55 + i);
      }
    }
    if (gin >= 0 && deadwoodOf(hands[turn]) == 0) offer(159);
    return best == 159 ? gin : best;
  }

  void play(int move) {
    switch (move) {
      case 0:
        refused[turn] |= offered;
        hands[turn] |= stock[--stockCount];
        phase = Phase.discard;
        forced = false;
        offered = 0;
      case 1:
        passes++;
        turn = 1 - turn;
        offered = 0;
        if (passes == 2) {
          phase = Phase.draw;
          forced = true;
        }
      case 2:
        hands[turn] |= top;
        known[turn] |= top;
        pile &= ~top;
        taken = top;
        top = 0; // The view shows the card below; [below] puts it back.
        phase = Phase.discard;
        offered = 0;
        _below();
      case >= 3 && < 55:
        final bit = 1 << (move - 3);
        hands[turn] &= ~bit;
        known[turn] &= ~bit;
        threw[turn] |= bit;
        order.add(bit);
        pile |= bit;
        top = bit;
        offered = bit;
        thrown++;
        taken = 0;
        turn = 1 - turn;
        phase = Phase.draw;
        if (stockCount <= 2) points = 0;
      default:
        final gin = move >= 107;
        final bit = 1 << (move - (gin ? 107 : 55));
        final r = scoreHand(
          knocker: turn, knockerHand: bitsToCards(hands[turn] & ~bit), defenderHand: bitsToCards(hands[1 - turn]),
          kind: gin ? EndKind.gin : EndKind.knock,
        );
        points = r.winner == 0 ? r.points : -r.points;
    }
  }

  /// The pile's cards in order, bottom first.
  List<int> order = [];
  void _below() {
    order.removeLast();
    top = order.isEmpty ? 0 : order.last;
  }

  /// For native/playout.rs, seen by the player whose turn it is.
  List<int> state() => [
    turn, phase.index, forced ? 1 : 0, hands[turn], stockCount, pile, top, ...known, ...threw, ...refused, offered, taken,
    thrown, ...scores, passes, order.length, ...order,
  ];

  int playOut(FastNet net, int seat) {
    while (points == null) {
      play(choose(net));
    }
    return seat == 0 ? points! : -points!;
  }
}

/// Inputs of the "second opinion" network: the player's own [netFeatures], then the opponent's for a guessed hand.
const secondInputs = 2 * netInputs;

/// The opponent's half of [secondInputs], in the hand [h] of the player to move.
Float64List opponentFeatures(FastHand h, int opponentHand) => netFeaturesOf(
  hand: opponentHand, pile: h.pile, top: h.top, known: h.known[h.turn], threw: h.threw[h.turn], refused: h.refused[h.turn],
  taken: 0, phase: h.phase, mine: h.scores[1 - h.turn], theirs: h.scores[h.turn], stockCount: h.stockCount, thrown: h.thrown,
  carefulMove: 0,
);

/// Cards as bits; the top of [stock] is last.
typedef ImaginedDeal = ({int hand, double weight, List<int> stock});

/// Hands by [guesser] for the player of [view]. The guesses hold too many points late in a hand (measured
/// 2026-12-24), so with [tilt] above 0 each is one of four, picked by exp(-[tilt] x turns past the fourth x points left).
/// [holdsBack] is [HoldsBack.number]; it too picks one of four.
(List<int>, List<int>) dealFor(PlayerView view, FastNet guesser, {required int known, required int unseen, required int count, required int seed, double tilt = 0, double holdsBack = 0, OpponentMemory? memory}) {
  final missing = 10 - bitsToCards(known).length;
  final late = tilt * max(0, view.history.where((m) => m.seat != view.seat && m.action is Discard).length - 4);
  final back = ownTurn(view) >= HoldsBack.firstTurn ? holdsBack : 0.0;
  final each = (late > 0 || back != 0) && missing > 0 ? 4 : 1;
  final (hands, stocks) = guesser.deal(guesserFeatures(guesser, view, memory ?? OpponentMemory()), known: known, unseen: unseen, missing: missing, count: count * each, seed: seed);
  if (each == 1) return (hands, stocks);
  final random = Random(seed), size = stocks.length ~/ hands.length;
  final outHands = <int>[], outStocks = <int>[];
  for (var n = 0; n < hands.length; n += each) {
    final weights = [for (final d in hands.getRange(n, n + each).map(deadwoodOf)) exp(-late * d + (d <= 10 ? back : 0))];
    var at = random.nextDouble() * weights.reduce((a, b) => a + b), k = 0;
    while (k < each - 1 && (at -= weights[k]) > 0) {
      k++;
    }
    outHands.add(hands[n + k]);
    outStocks.addAll(stocks.getRange((n + k) * size, (n + k + 1) * size));
  }
  return (outHands, outStocks);
}

final class NetSearchPlayer implements Player {
  NetSearchPlayer(this.name, this.net, {required this.deals, required this.margin, required this.seed, this.keep = 4, this.floor = 0.01, this.worlds, this.guesser, this.waits = false, this.opponentWaits = 0, this.second, this.secondDeals = 0, this.weight = 0, this.record, this.most = 0, this.surely = 2, this.tilt = 0, this.style, WinChances? table, FastNet? playouts}) : _table = table ?? winTable, _playouts = playouts ?? net;

  final WinChances _table;

  /// Plays the moves out that [net] picks; a smaller network is faster here.
  final FastNet _playouts;

  /// Above [deals]: up to this many deals for moves that are close, see [_untilClear].
  final int most;
  final double surely;

  /// How much stronger the guessed hands are made late in a hand, see [dealFor].
  final double tilt;

  /// What the caller told of this game's finished hands; for a [guesser] that takes it.
  final memory = OpponentMemory();

  /// Corrects the guessed hands by what the opponent showed before, if there is one; [sawHand] teaches it.
  final HoldsBack? style;
  PlayerView? _last;

  /// Only remembers [view] as the last one before the hand's end; [decide] does so itself.
  void saw(PlayerView view) => _last = view;

  /// [s] has just ended a hand in which this player sat at [me].
  void sawHand(GameState s, int me) {
    memory.sawHand(s, me);
    final view = _last;
    _last = null;
    if (style == null || view == null || view.handNo != s.handNo || s.lastHand!.knocker != me || ownTurn(view) < HoldsBack.firstTurn) return;
    final known = cardsToBits(knownOpponentCards(view));
    final unseen = cardsToBits(fullDeck()) & ~(cardsToBits(view.hand) | cardsToBits(view.discardPile) | known);
    final (hands, _) = dealFor(view, guesser!, known: known, unseen: unseen, count: 200, seed: view.history.length, memory: memory);
    style!.learn(share: hands.where((h) => deadwoodOf(h) <= 10).length / hands.length, could: deadwoodOf(cardsToBits(s.hands[1 - me])) <= 10);
  }

  /// Deals played out in all by [_untilClear].
  int dealt = 0;

  /// The "second opinion" network: the chance to win after each move, given the opponent's hand. It looks at
  /// [secondDeals] imagined hands, the first [deals] of which are played out too (none if [weight] is 1).
  final FastNet? second;
  final int secondDeals;

  /// 0: it only takes the luck of the guessed hands out of the playouts; 1: it decides alone.
  final double weight;

  /// Told of every decision played out: the moves as outputs, and per move and deal the chance to win.
  final void Function(Float64List mine, FastHand start, List<int> hands, List<int> moves, List<List<double>> chances)? record;

  /// Whether it also tries to wait for gin after its two best discards when it could knock.
  final bool waits;

  /// The share of the imagined opponents that wait for gin, in percent.
  final int opponentWaits;

  /// Our card-by-card guessing network, dealing in native code; goes before [worlds].
  final FastNet? guesser;

  /// Where the imagined deals come from; null for the Teacher's guess.
  final Future<List<ImaginedDeal>> Function(PlayerView, List<Action>, int count)? worlds;

  @override
  final String name;
  final FastNet net;
  final int deals;
  final double margin;
  final int seed;

  /// At most this many moves are compared, each with at least [floor] chance by the network.
  final int keep;
  final double floor;
  int asked = 0, searched = 0, changed = 0, waited = 0;
  final watch = Stopwatch();

  /// The chance to win the game per output, from 0 to 1, for the moves of the last decision it played out.
  Map<int, double> chances = const {};

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    watch.start();
    _last = view;
    final d = Decision(await _pick(view, [for (final a in legal) if (a is! BigGin) a]));
    watch.stop();
    return d;
  }

  Future<Action> _pick(PlayerView view, List<Action> legal) async {
    asked++;
    chances = const {};
    final gin = legal.whereType<Gin>().firstOrNull;
    if (gin != null) return gin;
    if (legal.length == 1) return legal.single;
    final y = List.of(net.forward(netFeatures(view, legal)));
    double score(Action a) => y[netActionIndex(a)];
    final order = [...legal]..sort((a, b) => score(b).compareTo(score(a)));
    final top = score(order.first);
    final total = legal.fold(0.0, (t, a) => t + exp(score(a) - top));
    final moves = [for (final a in order.take(keep)) if (exp(score(a) - top) / total >= floor) a];
    // Whether to knock is always a question, however sure the network is.
    for (final kind in [order.whereType<Knock>().firstOrNull, order.whereType<Discard>().firstOrNull]) {
      if (kind != null && order.any((a) => a is Knock) && !moves.contains(kind)) moves.add(kind);
    }
    if (moves.length == 1) return moves.single;
    searched++;
    final knockAt = List.filled(moves.length, 10, growable: true);
    if (waits && legal.any((a) => a is Knock)) {
      for (final a in moves.whereType<Discard>().take(2).toList()) {
        moves.add(a);
        knockAt.add(0);
      }
    }

    final random = Random(seed * 100003 + view.handNo * 1009 + view.history.length);
    final known = cardsToBits(knownOpponentCards(view));
    final unseen = cardsToBits(fullDeck()) & ~(cardsToBits(view.hand) | cardsToBits(view.discardPile) | known);
    final turns = opponentTurns(view);
    final pile = [for (final c in view.discardPile) cardsToBits([c])];
    final nextDealer = view.handNo.isOdd ? 0 : 1;
    final results = [for (final _ in moves) <int>[]];
    final own = guesser;
    final hands = <int>[], stocks = <int>[];
    var weights = List.filled(deals, 1.0);
    if (own != null) {
      final (h, s) = dealFor(view, own, known: known, unseen: unseen, count: max(deals, secondDeals), seed: random.nextInt(1 << 32), tilt: tilt, holdsBack: style?.number ?? 0, memory: memory);
      hands.addAll(h);
      stocks.addAll(s);
    } else {
      final imagined = await worlds?.call(view, legal, deals);
      weights = [for (var n = 0; n < deals; n++) imagined?[n].weight ?? 1.0];
      for (var n = 0; n < deals; n++) {
        hands.add(imagined?[n].hand ?? imagineHand(known: known, unseen: unseen, turns: turns, random: random));
        stocks.addAll(imagined?[n].stock ?? ([for (var r = unseen & ~hands[n]; r != 0; r &= r - 1) r & -r]..shuffle(random)));
      }
    }
    for (final (n, opponent) in hands.indexed) {
      final stock = stocks.sublist(n * view.stockCount, (n + 1) * view.stockCount);
      if (bitsToCards(opponent).length != 10 || opponent & known != known || opponent & ~(known | unseen) != 0 || stock.fold(0, (a, b) => a | b) != unseen & ~opponent) {
        throw StateError('an impossible deal');
      }
    }
    final start = FastHand.of(view, legal, hands[0], stocks.sublist(0, view.stockCount))..order = pile;
    if (most > deals && own != null) {
      return _untilClear(view, moves, start, hands, stocks, (count) => dealFor(view, own, known: known, unseen: unseen, count: count, seed: random.nextInt(1 << 32), tilt: tilt, holdsBack: style?.number ?? 0, memory: memory));
    }
    if (second != null) return _withSecond(view, legal, moves, start, hands, stocks);
    final out = _playouts.playOut(start.state(), hands, stocks, [for (final m in moves) netActionIndex(m)], [
      ...knockAt,
      for (var n = 0; n < deals; n++) n * 100 < opponentWaits * deals ? 0 : 10,
    ]);
    for (var n = 0; n < deals; n++) {
      for (var i = 0; i < moves.length; i++) {
        final points = out[2 * (n * moves.length + i)];
        results[i].add(_table.steps(
          mine: view.scores[view.seat] + max(points, 0), theirs: view.scores[1 - view.seat] + max(-points, 0),
          dealing: view.seat == nextDealer,
        ));
      }
    }
    record?.call(netFeatures(view, legal), start, hands, [for (final m in moves) netActionIndex(m)], [
      for (final r in results) [for (final x in r) x / WinChances.certain],
    ]);
    chances = {
      for (var i = 0; i < moves.length; i++)
        if (knockAt[i] == 10) netActionIndex(moves[i]): results[i].fold(0, (a, b) => a + b) / deals / WinChances.certain,
    };
    var best = 0;
    var bestLead = 0.0;
    for (var i = 1; i < moves.length; i++) {
      final diff = [for (var n = 0; n < deals; n++) results[i][n] - results[0][n]];
      final total = weights.reduce((a, b) => a + b);
      var mean = 0.0, squares = 0.0;
      for (var n = 0; n < deals; n++) {
        mean += weights[n] * diff[n] / total;
      }
      for (var n = 0; n < deals; n++) {
        squares += pow(weights[n] / total * (diff[n] - mean), 2);
      }
      if (mean > margin * sqrt(squares * deals / (deals - 1)) && mean > bestLead) {
        best = i;
        bestLead = mean;
      }
    }
    if (moves[best] != moves[0]) changed++;
    if (knockAt[best] == 0) waited++;
    return moves[best];
  }

  /// Per move and deal, the chance to win by playing it out.
  List<List<double>> _played(PlayerView view, FastHand start, List<int> hands, List<int> stocks, List<int> which) {
    final nextDealer = view.handNo.isOdd ? 0 : 1;
    final out = _playouts.playOut(start.state(), hands, stocks, which, List.filled(which.length + hands.length, 10));
    return [
      for (var i = 0; i < which.length; i++)
        [
          for (var n = 0; n < hands.length; n++)
            _table.steps(
                  mine: view.scores[view.seat] + max(out[2 * (n * which.length + i)], 0),
                  theirs: view.scores[1 - view.seat] + max(-out[2 * (n * which.length + i)], 0),
                  dealing: view.seat == nextDealer,
                ) /
                WinChances.certain,
        ],
    ];
  }

  /// Plays out more deals, twice as many in all each round and at most [most], while moves are too close to call:
  /// a move [surely] standard errors behind the best one drops out.
  Action _untilClear(PlayerView view, List<Action> moves, FastHand start, List<int> hands, List<int> stocks, (List<int>, List<int>) Function(int count) more) {
    final outputs = [for (final m in moves) netActionIndex(m)];
    final results = [for (final _ in moves) <double>[]];
    var left = [for (var i = 0; i < moves.length; i++) i];
    // How far move a is ahead of move b, and the error of that, on the deals both have seen.
    (double, double) lead(int a, int b) {
      final n = min(results[a].length, results[b].length);
      var sum = 0.0, squares = 0.0;
      for (var k = 0; k < n; k++) {
        final d = results[a][k] - results[b][k];
        sum += d;
        squares += d * d;
      }
      final mean = sum / n;
      return (mean, sqrt(max(0, squares / n - mean * mean) / (n - 1)));
    }

    var best = 0;
    while (true) {
      final round = _played(view, start, hands, stocks, [for (final i in left) outputs[i]]);
      for (final (k, i) in left.indexed) {
        results[i].addAll(round[k]);
      }
      best = left.reduce((a, b) => lead(b, a).$1 > 0 ? b : a);
      left = left.where((i) {
        final (ahead, error) = lead(best, i);
        return i == best || ahead <= surely * error;
      }).toList();
      final seen = results[best].length;
      if (left.length == 1 || seen >= most) break;
      (hands, stocks) = more(min(seen, most - seen));
    }
    dealt += results[best].length;
    chances = {for (final (i, m) in outputs.indexed) m: results[i].reduce((a, b) => a + b) / results[i].length};
    if (best != 0) {
      final (ahead, error) = lead(best, 0);
      if (ahead <= margin * error) best = 0;
    }
    if (best != 0) changed++;
    return moves[best];
  }

  Action _withSecond(PlayerView view, List<Action> legal, List<Action> moves, FastHand start, List<int> hands, List<int> stocks) {
    final outputs = [for (final m in moves) netActionIndex(m)];
    List<List<double>> played(List<int> which, int count) =>
        _played(view, start, hands.sublist(0, count), stocks.sublist(0, count * view.stockCount), which);
    double mean(Iterable<double> x) => x.reduce((a, b) => a + b) / x.length;
    // The end of the hand needs no opinion: a knock is counted exactly.
    final knocks = [for (final m in outputs) if (m >= 55) m];
    final exact = knocks.isEmpty ? const <List<double>>[] : played(knocks, secondDeals);
    final said = [for (final m in outputs) if (m >= 55) exact[knocks.indexOf(m)] else Float64List(secondDeals)];
    final x = Float64List(secondInputs)..setAll(0, netFeatures(view, legal));
    for (var n = 0; n < secondDeals; n++) {
      x.setAll(netInputs, opponentFeatures(start, hands[n]));
      final y = second!.forward(x);
      for (final (i, m) in outputs.indexed) {
        if (m < 55) said[i][n] = 1 / (1 + exp(-y[m]));
      }
    }
    final value = [for (final s in said) mean(s)];
    // What the playouts add: how far they are from the second opinion on the same deals.
    final off = weight == 1 ? null : [
      for (final (i, p) in played(outputs, deals).indexed) [for (var n = 0; n < deals; n++) p[n] - said[i][n]],
    ];
    if (off != null) {
      for (final (i, o) in off.indexed) {
        value[i] += (1 - weight) * mean(o);
      }
    }
    chances = {for (final (i, m) in outputs.indexed) m: value[i]};
    var best = 0;
    for (var i = 1; i < moves.length; i++) {
      var error = 0.0;
      if (off != null && margin > 0) {
        final d = [for (var n = 0; n < deals; n++) off[i][n] - off[0][n]], m = mean(d);
        error = (1 - weight) * sqrt(d.fold(0.0, (t, v) => t + (v - m) * (v - m)) / (deals - 1) / deals);
      }
      if (value[i] - value[0] > margin * error && value[i] > value[best]) best = i;
    }
    if (best != 0) changed++;
    return moves[best];
  }
}
