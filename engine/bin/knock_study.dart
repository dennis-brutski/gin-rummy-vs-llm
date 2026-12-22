// Scratch tool: every knock, gin and passed-up knock of `net:` against a contest bot.
// dart run bin/knock_study.dart CLASSES BOT NET GAMES SEED JOBS > rows.tsv
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'src/contest_player.dart';
import 'src/contest_vs_command.dart';

/// Points for [seat] when [seat] throws without knocking now and the network
/// plays both hands to the end.
Future<int> _playOn(GameState s, NetPlayer net) async {
  final seat = s.turn;
  var first = true;
  while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
    var legal = legalActions(s);
    if (first) legal = [for (final a in legal) if (a is Discard) a];
    first = false;
    var a = net.decideNow(viewFor(s, s.turn), legal).action;
    if (a is BigGin) a = legal.firstWhere((x) => x is Gin);
    s = apply(s, a);
  }
  final h = s.lastHand!;
  return h.winner == null ? 0 : (h.winner == seat ? h.points : -h.points);
}

Future<List<String>> _game(String classes, String bot, String path, int seed, int g) async {
  final gameSeed = seed + g ~/ 2;
  final net = NetPlayer(path);
  final rows = <String>[];
  final jobs = <Future<void> Function()>[];
  final proc = bot.startsWith('net') ? null : await ContestBot.start(classes, bot);
  final Player other = proc == null ? ContestRules('other', NetPlayer(path)) : ContestPlayer('other', proc.ask);
  final me = ContestRules('net', net);
  final mine = g.isEven ? 0 : 1;
  try {
    await playGame(mine == 0 ? [me, other] : [other, me], gameSeed, onDecision: (s, seat, legal, d) {
      if (s.phase != Phase.discard) return;
      final knocks = legal.whereType<Knock>().toList();
      final a = d.action;
      final gin = a is Gin || a is BigGin;
      if (knocks.isEmpty && !gin) return;
      final hand = s.hands[seat];
      int dw(Card c) => bestMelds([for (final x in hand) if (x != c) x]).deadwoodPoints;
      final throwIt = a is Knock ? a.discard : a is Gin ? a.discard : a is Discard ? a.card : hand.last;
      final kind = a is Knock ? 'knock' : gin ? 'gin' : 'wait';
      final low = knocks.isEmpty ? 0 : knocks.map((k) => dw(k.discard)).reduce((x, y) => x < y ? x : y);
      final own = s.history.where((m) => m.seat == seat && m.action is Discard).length;
      final shown = s.history.where((m) => m.seat != seat && (m.action is TakeDiscard || m.action is TakeUpcard)).length;
      final base = [seat == mine ? 'net' : 'bot', kind, low, a is Knock ? dw(throwIt) : low, own, s.stock.length, shown, bestMelds(s.hands[1 - seat]).deadwoodPoints, s.scores[seat], s.scores[1 - seat]];
      jobs.add(() async {
        var now = 0;
        var under = 0;
        if (kind != 'wait') {
          final h = apply(s, a is BigGin ? legal.firstWhere((x) => x is Gin) : a).lastHand!;
          now = h.winner == seat ? h.points : -h.points;
          under = h.undercut ? 1 : 0;
        }
        final on = kind == 'knock' ? await _playOn(s, net) : 0;
        rows.add([...base, now, under, on, '$gameSeed/$mine/${s.handNo}'].join('\t'));
      });
    });
  } on ContestForfeit {
    // The hands before the forfeit still count.
  } finally {
    await proc?.stop();
  }
  for (final j in jobs) {
    await j();
  }
  return rows;
}

Future<void> main(List<String> args) async {
  final [classes, bot, path, gamesText, seedText, jobsText] = args;
  final games = int.parse(gamesText), seed = int.parse(seedText);
  var next = 0, done = 0;
  final watch = Stopwatch()..start();
  Future<void> work() async {
    while (next < games) {
      final g = next++;
      final rows = await _isolated(classes, bot, path, seed, g);
      rows.forEach(stdout.writeln);
      if (++done % 50 == 0) stderr.writeln('$bot $done/$games ${watch.elapsed.inSeconds} s');
    }
  }

  await Future.wait([for (var j = 0; j < int.parse(jobsText); j++) work()]);
}

Future<List<String>> _isolated(String classes, String bot, String path, int seed, int g) =>
    Isolate.run(() => _game(classes, bot, path, seed, g));
