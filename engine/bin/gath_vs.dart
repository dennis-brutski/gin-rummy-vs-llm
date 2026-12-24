// Scratch tool: Gin Against the House (Rust bridge) against one of our bots, contest scoring.
// gath_vs BRIDGE STRENGTH OURS GAMES SEED JOBS
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'src/contest_vs_command.dart';
import 'src/net_search.dart' show ImaginedDeal;

// Its cards: spades, hearts, diamonds, clubs, each ace to king.
int _id(Card c) => (3 - c.suit.index) * 13 + c.rank - 1;

final class House implements Player {
  House(this._process, this._answers);
  final Process _process;
  final StreamIterator<String> _answers;
  final watch = Stopwatch();
  int asked = 0;

  /// What the hands of this game showed about the opponent.
  final profile = {'handsObserved': 0, 'totalOppKnocks': 0, 'sumOppKnockDw': 0, 'totalOppGins': 0};

  @override
  String get name => 'house';

  void sawHand(HandResult r, int me) {
    if (r.knocker == null) return;
    void add(String k, int n) => profile[k] = profile[k]! + n;
    add('handsObserved', 1);
    if (r.knocker == me) return;
    add('totalOppKnocks', 1);
    add('sumOppKnockDw', r.knockerMelds!.deadwoodPoints);
    if (r.kind == EndKind.gin) add('totalOppGins', 1);
  }

  Map<String, Object> _request(PlayerView v, List<Action> legal) {
    final upcard = v.history.map((m) => m.action).whereType<TakeUpcard>().firstOrNull?.card ?? v.discardPile.first;
    final starter = v.history.firstOrNull?.seat ?? v.seat;
    return {
      'view': {
        'me': v.seat,
        'hand': ([for (final c in v.hand) _id(c)]..sort()),
        'pile': [for (final c in v.discardPile) _id(c)],
        'up': _id(upcard),
        'stockCount': v.stockCount,
        'phase': v.phase == Phase.upcard ? 'first' : v.phase == Phase.discard ? 'disc' : legal.length == 1 ? 'forced' : 'draw',
        'taken': v.takenThisTurn == null ? -1 : _id(v.takenThisTurn!),
        'dealer': 1 - starter,
        'score': [v.scores[v.seat], v.scores[1 - v.seat]],
        'knockLimit': 10,
        'targetScore': 100,
        'log': [
          for (final (:seat, :action) in v.history)
            switch (action) {
              PassUpcard() => {'p': seat, 't': 'pass'},
              TakeUpcard(:final card) || TakeDiscard(:final card) => {'p': seat, 't': 'take', 'c': _id(card)},
              DrawStock() => {'p': seat, 't': 'stock'},
              Discard(:final card) => {'p': seat, 't': 'disc', 'c': _id(card), 'knock': false},
              _ => throw StateError('hand is over'),
            },
        ],
      },
      'profile': profile,
    };
  }

  /// [count] likely opponent hands with a stock (top last) and a weight, from the `worlds` bridge.
  Future<List<ImaginedDeal>> worlds(PlayerView v, List<Action> legal, int count) async {
    _process.stdin.writeln(jsonEncode({..._request(v, legal), 'count': count}));
    if (!await _answers.moveNext()) throw StateError('the bridge stopped');
    int bit(int id) => 1 << ((3 - id ~/ 13) * 13 + id % 13);
    return [
      for (final row in (jsonDecode(_answers.current) as List).cast<List<dynamic>>())
        (
          hand: [for (var id = 0; id < 52; id++) if ((row[0] as int) >> id & 1 == 1) bit(id)].fold(0, (a, b) => a | b),
          weight: (row[1] as num).toDouble(),
          stock: [for (final id in row.skip(2).toList().reversed) bit(id as int)],
        ),
    ];
  }

  @override
  Future<Decision> decide(PlayerView v, List<Action> legal) async {
    final request = _request(v, legal);
    watch.start();
    asked++;
    _process.stdin.writeln(jsonEncode(request));
    if (!await _answers.moveNext()) throw StateError('the bridge stopped at ${jsonEncode(request)}');
    watch.stop();
    final a = jsonDecode(_answers.current) as Map<String, dynamic>;
    values = [
      for (final c in (a['values'] as List? ?? const []).cast<Map<String, dynamic>>())
        [_action(c['a'] as Map<String, dynamic>, legal).id, c['win'], c['points'], c['error'], c['deals']],
    ];
    return Decision(_action(a, legal));
  }

  /// His numbers for the moves of his last decision, if the bridge sends them: move, chance to win the game,
  /// points, error of the chance, deals.
  List<List<Object?>> values = const [];

  static Action _action(Map<String, dynamic> a, List<Action> legal) => switch (a['t']) {
      'pass' => legal.whereType<PassUpcard>().single,
      'stock' => const DrawStock(),
      'take' => legal.firstWhere((x) => x is TakeUpcard || x is TakeDiscard),
      'disc' when a['knock'] == true => legal.firstWhere((x) => (x is Knock && _id(x.discard) == a['c']) || (x is Gin && _id(x.discard) == a['c'])),
      'disc' => legal.firstWhere((x) => x is Discard && _id(x.card) == a['c']),
      _ => throw StateError('$a'),
    };
}

Future<(GameRecord, int, int)> _game(String bridge, String strength, String ours, int seed, int g) async {
  final gameSeed = seed + g ~/ 2;
  final process = await Process.start(bridge, [strength, '${seed * 1000 + g}']);
  unawaited(process.stderr.forEach(stderr.add));
  final house = House(process, StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter())));
  final me = ContestRules(ours, botByName(ours, gameSeed));
  final seat = g.isEven ? 0 : 1;
  try {
    final r = await playGame(seat == 0 ? [house, me] : [me, house], gameSeed, onDecision: (s, turn, legal, d) {
      if (d.action is Knock || d.action is Gin) house.sawHand(apply(s, d.action).lastHand!, seat);
    });
    return (r, house.watch.elapsedMilliseconds, house.asked);
  } finally {
    await process.stdin.close();
    await process.exitCode;
  }
}

Future<(GameRecord, int, int)> _isolated(String b, String st, String o, int s, int g) => Isolate.run(() => _game(b, st, o, s, g));

Future<void> main(List<String> args) async {
  final [bridge, strength, ours, gamesText, seedText, jobsText] = args;
  final games = int.parse(gamesText), seed = int.parse(seedText);
  final records = <GameRecord>[];
  final watch = Stopwatch()..start();
  var next = 0, ms = 0, asked = 0;
  Future<void> work() async {
    while (next < games) {
      final g = next++;
      final (r, t, n) = await _isolated(bridge, strength, ours, seed, g);
      records.add(r);
      ms += t;
      asked += n;
      final min = watch.elapsedMilliseconds / 60000;
      final won = records.where((x) => x.winner != null && x.players[x.winner!] != 'house').length;
      print('game ${g + 1} seed ${r.seed}: ${r.winner == null ? 'nobody' : r.players[r.winner!]} won ${r.finalScores[g % 2]}–${r.finalScores[1 - g % 2]} in ${r.hands} hands  [${records.length}/$games, ours $won, ${min.toStringAsFixed(1)} min, about ${(min / records.length * (games - records.length)).toStringAsFixed(1)} min left]');
    }
  }

  await Future.wait([for (var j = 0; j < int.parse(jobsText); j++) work()]);
  String p(double x) => '${(x * 100).toStringAsFixed(1)}%';
  final pair = evaluate(['house', ours], records).pairs.single;
  for (final s in [pair.a, pair.b]) {
    print('${s.player} won ${s.wins} of ${s.games}: ${p(s.winRate)} [${p(s.interval.lo)}–${p(s.interval.hi)}], hands ${p(s.handWinRate)}, gin ${p(s.ginShare)}, undercuts ${p(s.undercutShare)}, ${s.averagePoints.round()} points per game');
  }
  print('house: ${(ms / asked).toStringAsFixed(0)} ms per decision, ${(asked / games).toStringAsFixed(0)} decisions per game');
}
