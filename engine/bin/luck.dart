// Takes the luck of the cards out of games search_vs wrote (env RECORD). For every dealt hand and every card drawn from the
// stock it plays out, with the network in both seats and both hands open, how much better the chance to win is than with an
// average card. The average of that luck is 0 whatever the network is worth, so the corrected share of games won is as
// right as the plain one, only with less noise (AIVAT without its part for the players' own moves).
// luck NET FILE [FILE2]   env FASTNET, WIN_TABLE, DEALS (playouts per card, 64), JOBS (4), GAMES (only the first ones)
// FILE2: a match on the same deals; also prints how much better the first player of FILE does than that of FILE2.
// The luck per game is kept in FILE.luck, so the same command goes on after a stop; other settings need that file gone.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'src/fast_net.dart';
import 'src/luck_sums.dart';
import 'src/net_search.dart';

/// Seat 0's chance to win the game per playout, for points of the player [seat] in a hand of [s].
double _chance(GameState s, int seat, int points) {
  final steps = winTable.steps(
    mine: s.scores[seat] + max(points, 0), theirs: s.scores[1 - seat] + max(-points, 0), dealing: seat != s.dealer,
  );
  return (seat == 0 ? steps : WinChances.certain - steps) / WinChances.certain;
}

double _mean(Iterable<double> x) => x.reduce((a, b) => a + b) / x.length;

/// The chances of seat 0 when the player to move in [h] plays [move], on every one of [stocks].
List<double> _played(FastNet net, GameState s, FastHand h, int move, List<List<int>> stocks) {
  final out = net.playOut(h.state(), List.filled(stocks.length, h.hands[1 - h.turn]), [for (final x in stocks) ...x], [move], List.filled(1 + stocks.length, 10));
  return [for (var n = 0; n < stocks.length; n++) _chance(s, h.turn, out[2 * n])];
}

/// The chance of seat 0 right after a deal, over [count] orders of the stock.
double _dealt(FastNet net, GameState s, List<int> hands, int upcard, List<int> stock, int count, Random random) {
  final h = FastHand(
    turn: 1 - s.dealer, phase: Phase.upcard, forced: false, hands: hands, stock: stock, stockCount: stock.length, pile: upcard, top: upcard,
    known: [0, 0], threw: [0, 0], refused: [0, 0], offered: 0, taken: 0, thrown: 0, scores: s.scores, passes: 0,
  )..order = [upcard];
  return _mean(_played(net, s, h, h.choose(net), [for (var n = 0; n < count; n++) List.of(stock)..shuffle(random)]));
}

double _luckOfDeal(FastNet net, GameState s, int deals, Random random) {
  int bit(Card c) => cardsToBits([c]);
  final real = _dealt(net, s, [for (final h in s.hands) cardsToBits(h)], bit(s.discardPile.single), [for (final c in s.stock) bit(c)], deals, random);
  final deck = [for (final c in fullDeck()) bit(c)];
  int all(Iterable<int> x) => x.reduce((a, b) => a | b);
  final others = [
    for (var n = 0; n < deals; n++)
      () {
        deck.shuffle(random);
        return _dealt(net, s, [all(deck.take(10)), all(deck.getRange(10, 20))], deck[20], deck.sublist(21), 1, random);
      }(),
  ];
  return real - _mean(others);
}

/// [s] is about to draw from the stock.
double _luckOfDraw(FastNet net, GameState s, int deals, Random random) {
  final stock = [for (final c in s.stock) cardsToBits([c])];
  final size = stock.length, drawn = stock.last;
  if (size == 1) return 0;
  final rest = stock.sublist(0, size - 1);
  final real = <List<int>>[], others = <List<int>>[];
  final next = <int>[];
  for (var n = 0; n < deals; n++) {
    if (next.isEmpty) next.addAll(List.of(rest)..shuffle(random));
    final order = [...rest..shuffle(random), drawn];
    real.add(order);
    // The same order with another card in the place of the drawn one: most of the later luck is equal on both sides.
    final card = next.removeLast();
    others.add([for (final c in order) c == drawn ? card : c == card ? drawn : c]);
  }
  final h = FastHand.of(viewFor(s, s.turn), legalActions(s), cardsToBits(s.hands[1 - s.turn]), stock)..order = [for (final c in s.discardPile) cardsToBits([c])];
  final out = _played(net, s, h, 0, [...real, ...others]);
  // The average card is the drawn one in 1 of [size] cases.
  return (size - 1) / size * (_mean(out.take(deals)) - _mean(out.skip(deals)));
}

/// The luck of the match's first player, who sits at seat 0 in odd games.
GameLuck _luck(FastNet net, Map<String, dynamic> g, int deals) {
  final number = g['game'] as int;
  final first = number.isOdd ? 0 : 1;
  final random = Random(number * 7919 + 1);
  var s = newGame(g['seed'] as int);
  var deal = _luckOfDeal(net, s, deals, random);
  final draws = [0.0, 0.0];
  for (final [id as String, _] in (g['moves'] as List).cast<List<dynamic>>()) {
    if (s.phase == Phase.handOver) {
      s = nextHand(s);
      deal += _luckOfDeal(net, s, deals, random);
    }
    final a = actionFromId(id);
    if (a is DrawStock) draws[s.turn] += _luckOfDraw(net, s, deals, random);
    s = apply(s, a);
  }
  if (s.phase == Phase.gameOver && s.lastHand!.winner != g['winner']) throw StateError('game $number ends differently');
  final sign = first == 0 ? 1 : -1;
  return (game: number, seed: g['seed'] as int, won: g['winner'] == first, deal: sign * deal, own: sign * draws[first], theirs: sign * draws[1 - first]);
}

/// The games of [file], with their luck from [file].luck or worked out now.
Future<List<GameLuck>> _of(String file, int address) async {
  final env = Platform.environment;
  final deals = int.parse(env['DEALS'] ?? '64'), jobs = int.parse(env['JOBS'] ?? '4'), most = int.parse(env['GAMES'] ?? '1000000');
  final games = [for (final l in File(file).readAsLinesSync()) jsonDecode(l) as Map<String, dynamic>].where((g) => (g['game'] as int) <= most).toList();
  final kept = File('$file.luck');
  final done = {
    if (kept.existsSync())
      for (final l in kept.readAsLinesSync())
        if (luckFromJson(jsonDecode(l) as Map<String, dynamic>) case final x) x.game: x,
  };
  final open = [for (final g in games) if (!done.containsKey(g['game'])) g];
  final watch = Stopwatch()..start();
  var next = 0, ready = 0;
  Future<void> work() async {
    while (next < open.length) {
      final x = await _isolated(address, open[next++], deals);
      done[x.game] = x;
      kept.writeAsStringSync('${jsonEncode(luckToJson(x))}\n', mode: FileMode.append);
      final min = watch.elapsedMilliseconds / 60000;
      if (++ready % 50 == 0 || ready == open.length) print('$file: $ready/${open.length} games, ${min.toStringAsFixed(1)} min, about ${(min / ready * (open.length - ready)).toStringAsFixed(1)} min left');
    }
  }

  await Future.wait([for (var j = 0; j < jobs; j++) work()]);
  return [for (final g in games) done[g['game']]!];
}

Future<GameLuck> _isolated(int address, Map<String, dynamic> g, int deals) => Isolate.run(() => _luck(FastNet.at(address), g, deals));

Future<void> main(List<String> args) async {
  final address = FastNet(NetWeights.load(args.first)).address;
  final matches = [for (final f in args.skip(1)) await _of(f, address)];
  for (final (i, m) in matches.indexed) {
    print('\n${args[i + 1]}');
    printLuck(m);
  }
  if (matches.length == 2) {
    print('\nfirst file minus second, on the same deals');
    printDifference(matches[0], matches[1]);
  }
}
