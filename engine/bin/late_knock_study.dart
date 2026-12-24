// Every point where our search bot could knock: what it expected from knocking and from waiting, and what
// really happens. The move it did not make is played out against the real opponent, from the real cards.
// late_knock_study NET BRIDGE GAMES SEED JOBS > rows.tsv   (env FASTNET, GUESS; BRIDGE: folder of `bridge`, or `net` / `search` for our own bot without / with search)
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'gath_vs.dart' show House;
import 'src/fast_net.dart';
import 'src/net_search.dart';
import 'src/styled_player.dart';

const _deals = 300;

/// With env TILTS (in thousandths, "0,10,20") it plays nothing out but tells the undercuts expected at each tilt.
final _tilts = [for (final t in (Platform.environment['TILTS'] ?? '').split(',')) if (t.isNotEmpty) int.parse(t) / 1000];
const _columns = [
  'did', 'low', 'turn', 'stock', 'shown', 'opp', 'mine', 'theirs', // the position; opp: the opponent's real points
  'said_knock', 'said_wait', // chance to win the game by the search, -1 if it did not look
  'guess_points', 'guess_under', // the knock against the guessed hands
  'real_points', 'real_under', // the knock against the real hand
  'wait_points', 'real_knock', 'real_wait', // playing on against the real opponent; chances to win the game
  'hand',
];

int _points(HandResult h, int seat) => h.winner == null ? 0 : (h.winner == seat ? h.points : -h.points);

double _chance(GameState s, int seat, int points) =>
    WinChances.careful.steps(mine: s.scores[seat] + max(points, 0), theirs: s.scores[1 - seat] + max(-points, 0), dealing: s.dealer != seat) / WinChances.certain;

bool _over(GameState s) => s.phase == Phase.handOver || s.phase == Phase.gameOver;

Future<List<String>> _game(String net, String bridge, int seed, int g) async {
  final gameSeed = seed + g ~/ 2, me = g % 2;
  final own = bridge == 'net' || bridge == 'search';
  final process = own ? null : await Process.start('$bridge/bridge', ['tournament', '${seed * 1000 + g}']);
  unawaited(process?.stderr.forEach(stderr.add));
  final house = process == null ? null : House(process, StreamIterator(process.stdout.transform(utf8.decoder).transform(const LineSplitter())));
  final guesser = FastNet(NetWeights.load('${Platform.environment['GUESS']}/mixed.json', inputs: guessInputs + 53, outputs: guessOutputs), inputs: guessInputs + 53, outputs: guessOutputs);
  NetSearchPlayer searcher(int seat) => NetSearchPlayer('$seat', FastNet(NetWeights.cached(net)), deals: 60, margin: 0, seed: gameSeed * 2 + seat, guesser: guesser, most: 960, surely: 1.5);
  final us = searcher(me);
  final Player them = house ?? (bridge == 'net' ? StyledPlayer(FastNet(NetWeights.cached(net))) : searcher(1 - me));
  final rows = <String>[];

  Future<GameState> step(GameState s, {bool waiting = false}) async {
    var legal = [for (final a in legalActions(s)) if (a is! BigGin) a];
    if (waiting) legal = [for (final a in legal) if (a is Discard) a];
    final d = await (s.turn == me ? us : them).decide(viewFor(s, s.turn), legal);
    return apply(s, d.action);
  }

  try {
    var s = newGame(gameSeed);
    while (s.phase != Phase.gameOver && s.handNo < 60) {
      if (s.phase == Phase.handOver) {
        s = nextHand(s);
        continue;
      }
      final legal = [for (final a in legalActions(s)) if (a is! BigGin) a];
      final knocks = legal.whereType<Knock>().toList();
      if (s.turn != me || knocks.isEmpty || legal.any((a) => a is Gin)) {
        final before = s;
        s = await step(s);
        if (_over(s) && s.lastHand!.knocker != null) house?.sawHand(s.lastHand!, 1 - me);
        if (before.history.length > 150) break;
        continue;
      }

      final v = viewFor(s, me);
      final action = (await us.decide(v, legal)).action;
      final said = us.chances;
      double best(Iterable<Action> of) => of.map((a) => said[netActionIndex(a)] ?? -1).fold(-1, max);
      final hand = s.hands[me];
      int low(Card c) => bestMelds([for (final x in hand) if (x != c) x]).deadwoodPoints;
      // The knock it made, or the one it would make: the best by the search, then by points left.
      final knock = action is Knock ? action : knocks.reduce((a, b) {
        final x = said[netActionIndex(a)] ?? -1, y = said[netActionIndex(b)] ?? -1;
        return y > x || (y == x && low(b.discard) < low(a.discard)) ? b : a;
      });

      final known = cardsToBits(knownOpponentCards(v)), missing = 10 - bitsToCards(known).length;
      final mine = cardsToBits([for (final c in hand) if (c != knock.discard) c]);
      var guessPoints = 0, guessUnder = 0;
      final (hands, _) = guesser.deal(guessFeatures(v), known: known, unseen: unseenCards(v), missing: missing, count: _deals, seed: gameSeed * 7919 + s.history.length);
      for (final h in hands) {
        final r = scoreHand(knocker: 0, knockerHand: bitsToCards(mine), defenderHand: bitsToCards(h), kind: EndKind.knock);
        guessPoints += _points(r, 0);
        if (r.undercut) guessUnder++;
      }

      if (_tilts.isNotEmpty) {
        final under = [
          for (final t in _tilts)
            dealFor(v, guesser, known: known, unseen: unseenCards(v), count: _deals, seed: gameSeed * 7919 + s.history.length, tilt: t).$1
                    .where((h) => scoreHand(knocker: 0, knockerHand: bitsToCards(mine), defenderHand: bitsToCards(h), kind: EndKind.knock).undercut).length / _deals,
        ];
        rows.add([
          action is Knock ? 'knock' : 'wait', s.history.where((m) => m.seat == me && m.action is Discard).length,
          apply(s, knock).lastHand!.undercut ? 1 : 0, ...under.map((x) => x.toStringAsFixed(3)), '$gameSeed/$me/${s.handNo}',
        ].join('\t'));
        s = apply(s, action);
        if (_over(s) && s.lastHand!.knocker != null) house?.sawHand(s.lastHand!, 1 - me);
        continue;
      }

      final real = apply(s, knock).lastHand!;
      final now = _points(real, me);
      // Playing on: what it did itself, or its best discard, with both real players to the end of the hand.
      final profile = {...?house?.profile};
      var on = action is Knock ? await step(s, waiting: true) : apply(s, action);
      final next = on;
      while (!_over(on)) {
        if (on.history.length > 150) break;
        on = await step(on);
      }
      house?.profile.addAll(profile);
      final later = _over(on) ? _points(on.lastHand!, me) : 0;
      rows.add([
        action is Knock ? 'knock' : 'wait', low(knock.discard), s.history.where((m) => m.seat == me && m.action is Discard).length, s.stock.length,
        s.history.where((m) => m.seat != me && (m.action is TakeDiscard || m.action is TakeUpcard)).length, bestMelds(s.hands[1 - me]).deadwoodPoints,
        s.scores[me], s.scores[1 - me], best(knocks).toStringAsFixed(4), best(legal.whereType<Discard>()).toStringAsFixed(4),
        (guessPoints / _deals).toStringAsFixed(2), (guessUnder / _deals).toStringAsFixed(3), now, real.undercut ? 1 : 0, later,
        _chance(s, me, now).toStringAsFixed(4), _chance(s, me, later).toStringAsFixed(4), '$gameSeed/$me/${s.handNo}',
      ].join('\t'));
      s = action is Knock ? apply(s, action) : next;
      if (_over(s) && s.lastHand!.knocker != null) house?.sawHand(s.lastHand!, 1 - me);
    }
  } finally {
    await process?.stdin.close();
    await process?.exitCode;
  }
  return rows;
}

Future<List<String>> _isolated(String net, String bridge, int seed, int g) => Isolate.run(() => _game(net, bridge, seed, g));

Future<void> main(List<String> args) async {
  final [net, bridge, gamesText, seedText, jobsText] = args;
  final games = int.parse(gamesText), seed = int.parse(seedText);
  final watch = Stopwatch()..start();
  var next = 0, done = 0;
  print(_columns.join('\t'));
  Future<void> work() async {
    while (next < games) {
      (await _isolated(net, bridge, seed, next++)).forEach(print);
      final min = watch.elapsedMilliseconds / 60000;
      stderr.writeln('${++done}/$games games, ${min.toStringAsFixed(1)} min, about ${(min / done * (games - done)).toStringAsFixed(1)} min left');
    }
  }

  await Future.wait([for (var j = 0; j < int.parse(jobsText); j++) work()]);
}
