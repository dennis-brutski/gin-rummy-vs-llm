// Plays every bot against every other and prints, for both sides of each pair,
// the win rate with its 95% Wilson interval, the average points per game and
// the shares of all hands played that it won by gin or big gin and by
// undercutting; then how many opponents each bot beats.
//
//   dart run bin/evaluate.dart --players greedy,careful,patient,random
//       --games 1000 --seed 1 [--jobs N]
import 'dart:io';
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/bots/bot_by_name.dart';
import 'package:gin_engine/src/evaluation.dart';

import 'src/options.dart';

final _usage =
    'usage: dart run bin/evaluate.dart --players <name,name,...> '
    '[--games N] [--seed S] [--jobs N]\n'
    'players: two or more different ones of $botNamesHelp';

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'players', 'games', 'seed', 'jobs'});
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final players = (opts['players'] ?? '').split(',');
  final games = int.tryParse(opts['games'] ?? '100');
  final seed = int.tryParse(opts['seed'] ?? '1');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (players.length < 2 ||
      players.toSet().length != players.length ||
      players.any((p) => !isBotName(p)) ||
      games == null ||
      games < 1 ||
      seed == null ||
      jobs == null ||
      jobs < 1) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  final records = await Future.wait([
    for (var job = 0; job < jobs; job++)
      Isolate.run(() => _play(players, games, seed, job, jobs)),
  ]);
  _report(evaluate(players, [for (final r in records) ...r]));
}

/// Every [jobs]-th game of the evaluation, from number [job] on.
Future<List<GameRecord>> _play(
  List<String> players,
  int games,
  int seed,
  int job,
  int jobs,
) async {
  final pairs = pairsOf(players);
  final records = <GameRecord>[];
  for (var i = job; i < pairs.length * games; i += jobs) {
    final (a, b) = pairs[i ~/ games];
    final g = i % games;
    final gameSeed = seed + g;
    final pair = [botByName(a, gameSeed * 2), botByName(b, gameSeed * 2 + 1)];
    // Seats alternate: on odd games b sits in seat 0.
    final record = await playGame(
      g.isOdd ? pair.reversed.toList() : pair,
      gameSeed,
    );
    records.add(_named(record, g.isOdd ? [b, a] : [a, b]));
  }
  return records;
}

/// [record] with the names given on the command line: a Teacher's own name
/// does not tell its settings.
GameRecord _named(GameRecord record, List<String> players) => GameRecord(
  seed: record.seed,
  players: players,
  winner: record.winner,
  finalScores: record.finalScores,
  hands: record.hands,
  handResults: record.handResults,
);

void _report(Evaluation result) {
  final width = result.opponentsBeaten.keys
      .map((name) => name.length)
      .reduce((a, b) => a > b ? a : b);
  for (final (:a, :b) in result.pairs) {
    stdout.writeln('${a.player} – ${b.player}, ${a.games} games');
    for (final side in [a, b]) {
      final (:lo, :hi) = side.interval;
      stdout.writeln(
        '  ${side.player.padRight(width)}  '
        'wins ${_pct(side.winRate)}% [${_pct(lo)}–${_pct(hi)}]  '
        'avg points ${side.averagePoints.round()}  '
        'gin ${_pct(side.ginShare)}%  '
        'undercut ${_pct(side.undercutShare)}%',
      );
    }
  }
  stdout.writeln('opponents beaten');
  for (final MapEntry(key: name, value: beaten)
      in result.opponentsBeaten.entries) {
    stdout.writeln(
      '  ${name.padRight(width)}  '
      '$beaten of ${result.opponentsBeaten.length - 1}',
    );
  }
}

String _pct(double x) => (x * 100).toStringAsFixed(1);
