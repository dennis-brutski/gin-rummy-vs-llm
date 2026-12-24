// The contest_vs command of bin/contest_vs.dart.
import 'dart:isolate';

import 'package:gin_engine/gin_engine.dart';

import 'contest_player.dart';

/// The start of the name of a contest bot; its Java class follows.
const _contest = 'contest:';

final _usage =
    'usage: dart run bin/contest_vs.dart CLASSES A B GAMES SEED JOBS\n'
    'CLASSES: the folder tool/contest/build.sh filled; A and B, different: '
    '$_contest<JavaClass>, $botNamesHelp;\n'
    'GAMES: even, every deal is played twice with the seats swapped; '
    'JOBS: games at once, at least 1';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> contestVsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  if (args case [
    final classes,
    final a,
    final b,
    final gamesText,
    final seedText,
    final jobsText,
  ]) {
    final games = int.tryParse(gamesText) ?? 0;
    final seed = int.tryParse(seedText);
    final jobs = int.tryParse(jobsText) ?? 0;
    bool known(String name) => name.startsWith(_contest) || isBotName(name);
    if (games >= 2 &&
        games.isEven &&
        seed != null &&
        jobs >= 1 &&
        a != b &&
        known(a) &&
        known(b)) {
      await _play(classes, a, b, games, seed, jobs, out);
      return 0;
    }
  }
  err.writeln(_usage);
  return 64;
}

Future<void> _play(
  String classes,
  String a,
  String b,
  int games,
  int seed,
  int jobs,
  StringSink out,
) async {
  final watch = Stopwatch()..start();
  final records = <GameRecord>[];
  var next = 0;
  Future<void> work() async {
    while (next < games) {
      final g = next++;
      final r = await _isolated(classes, a, b, seed, g);
      records.add(r);
      final minutes = watch.elapsed.inMilliseconds / 60000;
      final left = minutes / records.length * (games - records.length);
      out.writeln(
        'game ${g + 1} seed ${r.seed}: '
        '${r.winner == null ? 'nobody' : r.players[r.winner!]} won '
        '${r.finalScores[g % 2]}–${r.finalScores[1 - g % 2]} in ${r.hands} '
        'hands${r.hands == 0 ? ' (forfeit)' : ''}  [${records.length}/$games, ${minutes.toStringAsFixed(1)} min, '
        'about ${left.toStringAsFixed(1)} min left]',
      );
    }
  }

  await Future.wait([for (var j = 0; j < jobs; j++) work()]);
  final pair = evaluate([a, b], records).pairs.single;
  for (final side in [pair.a, pair.b]) {
    out.writeln(
      '${side.player} won ${side.wins} of ${side.games}: '
      '${_percent(side.winRate)} [${_percent(side.interval.lo)}–'
      '${_percent(side.interval.hi)}], '
      'hands ${_percent(side.handWinRate)}, gin ${_percent(side.ginShare)}, '
      'undercuts ${_percent(side.undercutShare)}, '
      '${side.averagePoints.round()} points per game',
    );
  }
}

String _percent(double share) => '${(share * 100).toStringAsFixed(1)}%';

/// [_game] in its own isolate. A function of its own, so that the closure
/// holds nothing that cannot be sent, such as stdout.
Future<GameRecord> _isolated(
  String classes,
  String a,
  String b,
  int seed,
  int g,
) => Isolate.run(() => _game(classes, a, b, seed, g));

/// Game [g]: games 2k and 2k + 1 have the same deals, and [a] sits in seat 0,
/// then in seat 1.
Future<GameRecord> _game(
  String classes,
  String a,
  String b,
  int seed,
  int g,
) async {
  final gameSeed = seed + g ~/ 2;
  final running = <ContestBot>[];
  Future<Player> player(String name) async {
    if (!name.startsWith(_contest)) {
      return ContestRules(name, botByName(name, gameSeed));
    }
    final bot = await ContestBot.start(
      classes,
      name.substring(_contest.length),
    );
    running.add(bot);
    return ContestPlayer(name, bot.ask);
  }

  try {
    final players = [await player(a), await player(b)];
    return await playOrForfeit(
      g.isEven ? players : players.reversed.toList(),
      gameSeed,
    );
  } finally {
    for (final bot in running) {
      await bot.stop();
    }
  }
}

/// [playGame], but a [ContestForfeit] gives the game to the opponent, as in
/// the contest: a record without hands or points.
Future<GameRecord> playOrForfeit(List<Player> players, int seed, {void Function(GameState, int, List<Action>, Decision)? onDecision}) async {
  try {
    return await playGame(players, seed, onDecision: onDecision);
  } on ContestForfeit catch (e) {
    final names = [for (final p in players) p.name];
    return GameRecord(
      seed: seed,
      players: names,
      winner: 1 - names.indexOf(e.name),
      finalScores: const [0, 0],
      hands: 0,
      handResults: const [],
    );
  }
}

/// One of our bots under the contest's rules, which have no big gin: it goes
/// gin instead, for 25 points and not 31. [name] is the full name given on the
/// command line, which tells the sides apart.
final class ContestRules implements Player {
  ContestRules(this.name, this._player);

  @override
  final String name;
  final Player _player;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final decision = await _player.decide(view, legal);
    // With 11 cards melded some discard always leaves 10 melded.
    return decision.action is BigGin
        ? Decision(legal.firstWhere((a) => a is Gin))
        : decision;
  }
}
