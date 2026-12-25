// Scratch tool: matches of `net`, `search:DEALS:MARGIN`, `house` or `house:STRENGTH` (Rust bridge) and `contest:CLASS` (BRIDGE is then the folder of
// tool/contest/build.sh), contest scoring, each deal twice.
// search_vs BRIDGE NET A B GAMES SEED JOBS
// A player with a network and a score table of its own, instead of NET and env WIN_TABLE: `more:60:0:960:15@NET@TABLE`; TABLE may be
// missing, `careful` is Careful's. `PICKS+PLAYS` as NET: the first network picks the moves, the second plays them out.
// A seventh number of `more:` that is not 0 corrects the guessed hands by how the opponent holds back its knocks (HoldsBack), kept from
// game to game: `more:120:0:1920:20:0:8:1`. Games at the same time do not know of each other.
// Env RECORD: a file for every move of every game and what the players thought of it, a line per game (see game_replay_check.dart).
// Games already in it are not played again, so the same command goes on after a stop.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'gath_vs.dart' show House;
import 'src/contest_player.dart';
import 'src/contest_vs_command.dart';
import 'src/fast_net.dart';
import 'src/net_search.dart';
import 'src/opponent_memory.dart';
import 'src/own_guess.dart';

/// [nets]: per file the address and the inputs of the network, loaded once for all games.
typedef _Setup = ({String bridge, String net, String a, String b, int seed, Map<String, (int, int)> nets});

String get _guesses => '${Platform.environment['GUESS']}/mixed.json';
bool _dealsNatively(String name) => const {'fast', 'wait', 'second', 'more'}.contains(name.split(':').first);

({String setting, String net, WinChances? table}) _parse(String name, String net) {
  final parts = name.split('@');
  final table = parts.elementAtOrNull(2);
  return (setting: parts.first, net: parts.elementAtOrNull(1) ?? net, table: table == null ? null : table == 'careful' ? WinChances.careful : readWinTable(table));
}

/// The network that picks the moves and the one that plays them out; the same one without a `+`.
List<String> _pair(String net) => net.contains('+') ? net.split('+') : [net, net];

/// [learned]: what each player added to its [HoldsBack.curve], by its name.
typedef _Played = (GameRecord, int ms, int asked, int searched, int changed, int waited, String line, Map<String, List<double>> learned);

Future<_Played> _game(_Setup o, int g, Map<String, List<double>> known) async {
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

  Future<Player> player(String full) async {
    final (setting: name, net: netPath, :table) = _parse(full, o.net);
    if (name == 'net') return ContestRules(full, NetPlayer(netPath));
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
    // a fifth number makes the guessed hands stronger late in a hand, in thousandths (see dealFor); a sixth is the most
    // moves it compares, 4 without it, and then moves of 0.1% by the network count too, not only of 1%.
    final [kind, deals, margin, ...share] = name.split(':');
    // `once:` and `steps:` take them from our own guessing networks (env GUESS: their folder).
    final [picks, plays] = _pair(netPath);
    final own = kind == 'once' || kind == 'steps' || kind == 'mixed' ? OwnGuess('${Platform.environment['GUESS']}/$kind.json', steps: kind != 'once', seed: o.seed * 1000 + g) : null;
    final guesser = kind == 'guess' ? await start(['${o.bridge}/worlds', '${o.seed * 1000 + g}']) : null;
    // `fast:` is `mixed:` with the deals made in native code too.
    final dealer = _dealsNatively(name) ? FastNet.at(o.nets[_guesses]!.$1, inputs: o.nets[_guesses]!.$2, outputs: guessOutputs) : null;
    searches.add(NetSearchPlayer(full, FastNet.at(o.nets[picks]!.$1), playouts: FastNet.at(o.nets[plays]!.$1), table: table, deals: int.parse(deals), margin: double.parse(margin), seed: gameSeed * 2 + g % 2, worlds: guesser?.worlds ?? own?.worlds, guesser: dealer, waits: kind == 'wait', opponentWaits: kind == 'wait' ? int.parse(share.single) : 0,
        second: kind == 'second' ? FastNet(NetWeights.load(Platform.environment['SECOND']!, inputs: secondInputs), inputs: secondInputs) : null,
        secondDeals: kind == 'second' ? int.parse(share[0]) : 0, weight: kind == 'second' ? int.parse(share[1]) / 100 : 0,
        most: kind == 'more' ? int.parse(share[0]) : 0, surely: kind == 'more' ? int.parse(share[1]) / 10 : 2,
        style: kind == 'more' && share.length > 4 && share[4] != '0' ? HoldsBack(known[full]) : null,
        tilt: kind == 'more' && share.length > 2 ? int.parse(share[2]) / 1000 : 0,
        keep: kind == 'more' && share.length > 3 ? int.parse(share[3]) : 4, floor: kind == 'more' && share.length > 3 ? 0.001 : 0.01));
    if (guesser != null) houses[guesser] = searches.last;
    return searches.last;
  }

  final a = await player(o.a), b = await player(o.b);
  final seats = g.isEven ? [a, b] : [b, a];
  try {
    final moves = <List<Object>>[];
    void saw(GameState s, int turn, List<Action> legal, Decision d) {
      moves.add([
        d.action.id,
        switch (seats[turn]) {
          House(:final values) => values,
          NetSearchPlayer(:final chances) => [for (final x in legal) if (chances[netActionIndex(x)] case final c?) [x.id, c]],
          _ => const <Object>[],
        },
      ]);
      final after = apply(s, d.action);
      if (after.phase != Phase.handOver && after.phase != Phase.gameOver) return;
      for (final p in searches) {
        p.sawHand(after, seats.indexOf(p));
      }
      if (after.phase == Phase.gameOver) return;
      for (final MapEntry(key: h, value: p) in houses.entries) {
        h.sawHand(after.lastHand!, seats.indexOf(p));
      }
    }

    final r = contest.isNotEmpty ? await playOrForfeit(seats, gameSeed, onDecision: saw) : await playGame(seats, gameSeed, onDecision: saw);
    final learned = {
      for (final p in searches)
        if (p.style case final s?) p.name: [for (final (i, x) in s.curve.indexed) x - (known[p.name]?[i] ?? 0)],
    };
    int sum(int Function(NetSearchPlayer) f) => searches.fold(0, (t, p) => t + f(p));
    return (r, sum((p) => p.watch.elapsedMilliseconds), sum((p) => p.asked), sum((p) => p.searched), sum((p) => p.changed), sum((p) => p.waited),
        jsonEncode({'game': g + 1, 'seed': gameSeed, 'players': [for (final n in g.isEven ? [o.a, o.b] : [o.b, o.a]) n], 'winner': r.winner, 'final': r.finalScores, 'moves': moves, if (learned.isNotEmpty) 'learned': learned}), learned);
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

Future<_Played> _isolated(_Setup o, int g, Map<String, List<double>> known) => Isolate.run(() => _game(o, g, known));

Future<void> main(List<String> args) async {
  final [bridge, net, a, b, gamesText, seedText, jobsText] = args;
  final games = int.parse(gamesText);
  final nets = <String, (int, int)>{};
  for (final name in [a, b]) {
    final (:setting, net: path, table: _) = _parse(name, net);
    if (setting == 'net' || setting.startsWith('house') || setting.startsWith('contest:')) continue;
    for (final file in _pair(path)) {
      if (!nets.containsKey(file)) nets[file] = (FastNet(NetWeights.load(file)).address, netInputs);
    }
    if (_dealsNatively(setting) && !nets.containsKey(_guesses)) {
      final guesser = loadGuesser(_guesses);
      nets[_guesses] = (guesser.address, guesser.inputs);
    }
  }
  final o = (bridge: bridge, net: net, a: a, b: b, seed: int.parse(seedText), nets: nets);
  final records = <GameRecord>[];
  final record = Platform.environment['RECORD'];
  final done = <int>{};
  final known = <String, List<double>>{};
  void learn(Map<String, dynamic> learned) => learned.forEach((name, more) {
    final old = known[name];
    known[name] = [for (final (i, x) in (more as List).indexed) (x as num) + (old?[i] ?? 0)];
  });
  if (record != null && File(record).existsSync()) {
    for (final line in File(record).readAsLinesSync()) {
      final old = jsonDecode(line) as Map<String, dynamic>;
      final g = (old['game'] as int) - 1;
      if (old['seed'] != o.seed + g ~/ 2 || '${old['players']}' != '${g.isEven ? [a, b] : [b, a]}') throw StateError('$record holds another match');
      done.add(g);
      learn(old['learned'] as Map<String, dynamic>? ?? const {});
    }
    print('${done.length} games are in $record already');
  }
  final open = [for (var g = 0; g < games; g++) if (!done.contains(g)) g];
  final watch = Stopwatch()..start();
  var next = 0, ms = 0, asked = 0, searched = 0, changed = 0, waited = 0, won = 0;
  Future<void> work() async {
    while (next < open.length) {
      final g = open[next++];
      final (r, t, n, s, c, w, line, learned) = await _isolated(o, g, Map.of(known));
      learn(learned);
      if (record != null) File(record).writeAsStringSync('$line\n', mode: FileMode.append);
      records.add(r);
      ms += t;
      asked += n;
      searched += s;
      changed += c;
      waited += w;
      if (r.winner != null && r.players[r.winner!] == a) won++;
      final min = watch.elapsedMilliseconds / 60000;
      print('game ${g + 1} seed ${r.seed}: ${r.winner == null ? 'nobody' : r.players[r.winner!]} won ${r.finalScores[g % 2]}–${r.finalScores[1 - g % 2]} in ${r.hands} hands  [${records.length}/${open.length}, $a $won, ${min.toStringAsFixed(1)} min, about ${(min / records.length * (open.length - records.length)).toStringAsFixed(1)} min left]');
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
