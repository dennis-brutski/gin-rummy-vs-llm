// Scratch tool: matches of `net`, `search:DEALS:MARGIN`, `house` or `house:STRENGTH` (Rust bridge) and `contest:CLASS` (BRIDGE is then the folder of
// tool/contest/build.sh), contest scoring, each deal twice.
// search_vs BRIDGE NET A B GAMES SEED JOBS
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'gath_vs.dart' show House;
import 'src/contest_player.dart';
import 'src/contest_vs_command.dart';
import 'src/fast_net.dart';
import 'src/net_search.dart';
import 'src/opponent_memory.dart';
import 'src/own_guess.dart';

typedef _Setup = ({String bridge, String net, String a, String b, int seed});
typedef _Played = (GameRecord, int ms, int asked, int searched, int changed, int waited);

Future<_Played> _game(_Setup o, int g) async {
  final gameSeed = o.seed + g ~/ 2;
  final searches = <NetSearchPlayer>[];
  final houses = <House, Player>{};
  final contest = <ContestBot>[];
  Future<House> start(List<String> command) async {
    final p = await Process.start(command.first, command.sublist(1));
    unawaited(p.stderr.forEach(stderr.add));
    processes.add(p);
    return House(p, StreamIterator(p.stdout.transform(utf8.decoder).transform(const LineSplitter())));
  }

  Future<Player> player(String name) async {
    if (name == 'net') return ContestRules(name, NetPlayer(o.net));
    if (name.startsWith('contest:')) {
      contest.add(await ContestBot.start(o.bridge, name.substring(8)));
      return ContestPlayer(name, contest.last.ask);
    }
    if (name == 'house' || name.startsWith('house:')) {
      final h = await start(['${o.bridge}/bridge', name == 'house' ? 'tournament' : name.substring(6), '${o.seed * 1000 + g}']);
      return houses[h] = h;
    }
    // `guess:` takes the opponent's hands from the Rust bridge, `search:` from the Teacher's rule.
    // `wait:DEALS:MARGIN:SHARE` is `fast:` that also tries to wait for gin, against a SHARE in percent of opponents that do.
    // `second:DEALS:MARGIN:HANDS:WEIGHT` is `fast:` with the second opinion network (env SECOND), WEIGHT in percent.
    // `more:DEALS:MARGIN:MOST:ERRORS` is `fast:` with up to MOST deals while moves are within ERRORS (in tenths) of the best;
    // a fifth number makes the guessed hands stronger late in a hand, in thousandths (see dealFor).
    final [kind, deals, margin, ...share] = name.split(':');
    // `once:` and `steps:` take them from our own guessing networks (env GUESS: their folder).
    final own = kind == 'once' || kind == 'steps' || kind == 'mixed' ? OwnGuess('${Platform.environment['GUESS']}/$kind.json', steps: kind != 'once', seed: o.seed * 1000 + g) : null;
    final guesser = kind == 'guess' ? await start(['${o.bridge}/worlds', '${o.seed * 1000 + g}']) : null;
    // `fast:` is `mixed:` with the deals made in native code too.
    final dealer = kind == 'fast' || kind == 'wait' || kind == 'second' || kind == 'more' ? loadGuesser('${Platform.environment['GUESS']}/mixed.json') : null;
    searches.add(NetSearchPlayer(name, FastNet(NetWeights.cached(o.net)), deals: int.parse(deals), margin: double.parse(margin), seed: gameSeed * 2 + g % 2, worlds: guesser?.worlds ?? own?.worlds, guesser: dealer, waits: kind == 'wait', opponentWaits: kind == 'wait' ? int.parse(share.single) : 0,
        second: kind == 'second' ? FastNet(NetWeights.load(Platform.environment['SECOND']!, inputs: secondInputs), inputs: secondInputs) : null,
        secondDeals: kind == 'second' ? int.parse(share[0]) : 0, weight: kind == 'second' ? int.parse(share[1]) / 100 : 0,
        most: kind == 'more' ? int.parse(share[0]) : 0, surely: kind == 'more' ? int.parse(share[1]) / 10 : 2,
        tilt: kind == 'more' && share.length > 2 ? int.parse(share[2]) / 1000 : 0));
    if (guesser != null) houses[guesser] = searches.last;
    return searches.last;
  }

  final a = await player(o.a), b = await player(o.b);
  final seats = g.isEven ? [a, b] : [b, a];
  try {
    void saw(GameState s, int turn, List<Action> legal, Decision d) {
      final after = apply(s, d.action);
      if (after.phase != Phase.handOver) return;
      for (final p in searches) {
        p.memory.sawHand(after, seats.indexOf(p));
      }
      for (final MapEntry(key: h, value: p) in houses.entries) {
        h.sawHand(after.lastHand!, seats.indexOf(p));
      }
    }

    final r = contest.isNotEmpty ? await playOrForfeit(seats, gameSeed, onDecision: saw) : await playGame(seats, gameSeed, onDecision: saw);
    int sum(int Function(NetSearchPlayer) f) => searches.fold(0, (t, p) => t + f(p));
    return (r, sum((p) => p.watch.elapsedMilliseconds), sum((p) => p.asked), sum((p) => p.searched), sum((p) => p.changed), sum((p) => p.waited));
  } finally {
    for (final b in contest) {
      await b.stop();
    }
    for (final p in processes) {
      await p.stdin.close();
      await p.exitCode;
    }
  }
}

final processes = <Process>[];

Future<_Played> _isolated(_Setup o, int g) => Isolate.run(() => _game(o, g));

Future<void> main(List<String> args) async {
  final [bridge, net, a, b, gamesText, seedText, jobsText] = args;
  final games = int.parse(gamesText);
  final o = (bridge: bridge, net: net, a: a, b: b, seed: int.parse(seedText));
  final records = <GameRecord>[];
  final watch = Stopwatch()..start();
  var next = 0, ms = 0, asked = 0, searched = 0, changed = 0, waited = 0, won = 0;
  Future<void> work() async {
    while (next < games) {
      final g = next++;
      final (r, t, n, s, c, w) = await _isolated(o, g);
      records.add(r);
      ms += t;
      asked += n;
      searched += s;
      changed += c;
      waited += w;
      if (r.winner != null && r.players[r.winner!] == a) won++;
      final min = watch.elapsedMilliseconds / 60000;
      print('game ${g + 1} seed ${r.seed}: ${r.winner == null ? 'nobody' : r.players[r.winner!]} won ${r.finalScores[g % 2]}–${r.finalScores[1 - g % 2]} in ${r.hands} hands  [${records.length}/$games, $a $won, ${min.toStringAsFixed(1)} min, about ${(min / records.length * (games - records.length)).toStringAsFixed(1)} min left]');
    }
  }

  await Future.wait([for (var j = 0; j < int.parse(jobsText); j++) work()]);
  String p(double x) => '${(x * 100).toStringAsFixed(1)}%';
  final pair = evaluate([for (final n in [a, b]) n.split(':').first == 'house' ? 'house' : n], records).pairs.single;
  for (final s in [pair.a, pair.b]) {
    print('${s.player} won ${s.wins} of ${s.games}: ${p(s.winRate)} [${p(s.interval.lo)}–${p(s.interval.hi)}], hands ${p(s.handWinRate)}, gin ${p(s.ginShare)}, undercuts ${p(s.undercutShare)}, ${s.averagePoints.round()} points per game');
  }
  if (asked > 0) print('search: ${(ms / asked).round()} ms per decision, looked at ${p(searched / asked)}, changed ${p(changed / asked)}, waited for gin ${p(waited / asked)}');
}
