import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import '../duration_text.dart';
import 'house_player.dart';
import 'level_isolate.dart';
import 'levels.dart';
import 'match_record.dart';
import 'options.dart';
import 'process_player.dart';

/// `gin-bot match`: a level against another one or another program. An answer
/// of that program may take as long as [limit]. Gin Against the House is built
/// in [houseFolder], by default `house` next to this program.
Future<int> matchCommand(
  List<String> args,
  StringSink out,
  StringSink err, {
  Duration limit = const Duration(seconds: 120),
  String? houseFolder,
}) async {
  int usage([String? why]) {
    if (why != null) err.writeln(why);
    err.writeln(ginBotUsage);
    return 64;
  }

  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {
      ...['vs', 'level', 'games', 'seed', 'jobs', 'record', 'files'],
    });
  } on FormatException catch (e) {
    return usage(e.message);
  }
  final vs = opts['vs']?.trim() ?? '';
  final level = levelOf(opts['level']);
  final games = int.tryParse(opts['games'] ?? '100');
  final seed = int.tryParse(opts['seed'] ?? '1');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (vs.isEmpty) return usage('--vs is missing');
  if (games == null || games < 2 || games.isOdd) {
    return usage('--games must be even: each deal is played twice');
  }
  if (level == null || seed == null || jobs == null || jobs < 1) return usage();
  final house = switch (vs) {
    'house' || 'house:grandmaster' => (
      folder: houseFolder ?? '$ownFolder/house',
      grandmaster: vs != 'house',
    ),
    _ => null,
  };
  if (house != null && !isHouseBuilt(house.folder)) {
    err.writeln(
      '--vs $vs: Gin Against the House has to be built first, once. Run:\n'
      '${houseBuildCommand(house.folder)}',
    );
    return 1;
  }
  final opponent = Level.values.where((level) => level.id == vs).firstOrNull;
  // Meant as a level or a setting, not as a command.
  if (opponent == null &&
      house == null &&
      RegExp(r'^(level\d*|house:.*)$').hasMatch(vs)) {
    return usage('--vs $vs: there is no such opponent');
  }

  final match = _Match(
    level: level,
    opponent: opponent,
    house: house,
    vs: vs,
    seed: seed,
    limit: limit,
    files: BotFiles(opts['files'] ?? ownFolder),
  );
  MatchRecord? record;
  try {
    if (opts['record'] case final path?) {
      record = MatchRecord.open(path, match.description);
    }
    final played = {
      for (final MapEntry(:key, :value) in (record?.games ?? {}).entries)
        if (key < games) key: value,
    };
    if (played.isNotEmpty) {
      err.writeln('${played.length} of $games games are in the record');
    }
    await match.play(
      Queue.of([
        for (var g = 0; g < games; g++)
          if (!played.containsKey(g)) g,
      ]),
      jobs: jobs,
      onGame: (game, clock, left) {
        record?.add(game);
        played[game.number] = game;
        err.writeln(
          _progressLine(match, game, played.values, games, clock, left),
        );
      },
    );
    _report(out, match, [for (var g = 0; g < games; g++) played[g]!]);
    return 0;
  } on FormatException catch (e) {
    err.writeln(e.message);
    return 64;
  } on _Stopped catch (e) {
    err.writeln(e);
    return e.code;
  } on FileSystemException catch (e) {
    err.writeln('${e.message}: ${e.path}');
    return 1;
  } on ArgumentError catch (e) {
    // A network or a library that does not load.
    err.writeln(e);
    return 1;
  } finally {
    record?.close();
  }
}

/// Why a match ended before its last game.
final class _Stopped implements Exception {
  const _Stopped(this.why, this.code);

  final String why;

  /// The exit code of the program.
  final int code;

  @override
  String toString() => why;
}

/// Told after each game: the game, the time so far and how many games of this
/// run are left.
typedef _OnGame = void Function(
  PlayedGame game,
  ({Duration elapsed, int done}) clock,
  int left,
);

/// Where Gin Against the House was built, and which of its strengths plays.
typedef _House = ({String folder, bool grandmaster});

/// Side A is [level], side B its opponent: another level, Gin Against the House
/// or the command [vs].
final class _Match {
  _Match({
    required this.level,
    required this.opponent,
    required this.house,
    required this.vs,
    required this.seed,
    required this.limit,
    required this.files,
  });

  final Level level;
  final Level? opponent;
  final _House? house;
  final String vs;
  final int seed;
  final Duration limit;
  final BotFiles files;

  /// What side B is called.
  String get opponentName => house == null ? vs : 'house';

  /// What the summary says about side B; null for a command.
  String? get opponentDetails => switch ((opponent, house)) {
    (final level?, _) => _details(level),
    (_, (folder: _, :final grandmaster)) =>
      '${grandmaster ? 'grandmaster' : 'tournament'}, $houseCommit',
    _ => null,
  };

  /// All that decides how the games go, for the first line of the record.
  Map<String, Object?> get description => {
    'level': level.id,
    'opponent': vs,
    // The commit of the House has its networks.
    'networks': [
      level.network,
      house == null ? opponent?.network : houseCommit,
    ],
    'seed': seed,
  };

  final _isolates = <LevelIsolate>[];
  final _programs = <OtherBot>{};

  /// Why the match stops; null while it goes on.
  _Stopped? _stopped;

  /// Plays the games with the numbers [left], [jobs] at a time.
  ///
  /// When one fails or the user stops the program, all stop, every process is
  /// ended and this throws.
  Future<void> play(
    Queue<int> left, {
    required int jobs,
    required _OnGame onGame,
  }) async {
    if (left.isEmpty) return;
    // What is loaded here once is not loaded again in every isolate; and a
    // missing file is told before the first game.
    for (final level in {level, ?opponent}) {
      levelPlayer(level, files, seed: seed);
    }
    // The programs have process groups of their own, so Ctrl+C reaches only
    // this one.
    final signals = [
      for (final signal in [
        ProcessSignal.sigint,
        ProcessSignal.sigterm,
        ProcessSignal.sighup,
      ])
        signal.watch().listen(
          (_) => _stop(_Stopped('stopped', 128 + signal.signalNumber)),
        ),
    ];
    final clock = Stopwatch()..start();
    final all = left.length;
    var done = 0;

    Future<void> job() async {
      try {
        final isolate = await LevelIsolate.start(files);
        _isolates.add(isolate);
        while (_stopped == null && left.isNotEmpty) {
          final game = await _game(left.removeFirst(), isolate);
          if (_stopped != null) return;
          done++;
          onGame(game, (elapsed: clock.elapsed, done: done), all - done);
        }
      } on _Stopped catch (e) {
        _stop(e);
        // After a stop every game fails, for its players are gone; before it,
        // the first error is the reason.
        // ignore: avoid_catches_without_on_clauses
      } catch (e) {
        _stop(_Stopped('The match stopped: $e', 1));
      }
    }

    try {
      await Future.wait([for (var i = 0; i < min(jobs, all); i++) job()]);
    } finally {
      _endAll();
      for (final signal in signals) {
        await signal.cancel();
      }
    }
    if (_stopped case final stopped?) throw stopped;
  }

  void _stop(_Stopped why) {
    if (_stopped != null) return;
    _stopped = why;
    _endAll();
  }

  /// The games that still go on fail by this, and close their programs.
  void _endAll() {
    for (final isolate in _isolates) {
      isolate.stop();
    }
    for (final program in _programs) {
      unawaited(program.close());
    }
  }

  /// Plays game [number]: two in a row have the same deal, with side A in
  /// seat 0 and then in seat 1.
  Future<PlayedGame> _game(int number, LevelIsolate isolate) async {
    final game = SeriesGame(seed + number ~/ 2, seatOfA: number % 2);
    final seedOfB = game.seed * 2 + 1;
    final OtherBot? program = switch ((opponent, house)) {
      (_?, _) => null,
      (_, (:final folder, :final grandmaster)) => await HousePlayer.start(
        folder,
        grandmaster: grandmaster,
        seed: seedOfB,
        limit: limit,
      ),
      _ => await ProcessPlayer.start(vs, limit: limit),
    };
    if (program != null) _programs.add(program);
    try {
      // It may have been stopped while the program started.
      if (_stopped case final stopped?) throw stopped;
      final a = _Timed(isolate.player(level, seed: game.seed * 2));
      final b = _Timed(program ?? isolate.player(opponent!, seed: seedOfB));
      final played = await playSeriesGame(
        game,
        a: (_) => ContestRules(a),
        b: (_) => ContestRules(b),
        onHandOver: program?.handOver,
      );
      return PlayedGame(
        number,
        winner: played.winner,
        moves: [a.moves, b.moves],
        micros: [a.micros, b.micros],
      );
    } on BotError catch (e) {
      throw _Stopped(
        'The match stopped in the game with seed ${game.seed}, '
        '$vs in seat ${game.seatOf(Side.b)}.\n$e',
        1,
      );
    } finally {
      if (program != null) {
        await program.close();
        _programs.remove(program);
      }
    }
  }
}

/// Plays as [player] and takes the time of the decisions with a choice.
final class _Timed implements Player {
  _Timed(this.player);

  final Player player;
  var moves = 0;
  var micros = 0;

  @override
  String get name => player.name;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    if (legal.length < 2) return player.decide(view, legal);
    final watch = Stopwatch()..start();
    final decision = await player.decide(view, legal);
    moves++;
    micros += watch.elapsedMicroseconds;
    return decision;
  }
}

int _wins(Iterable<PlayedGame> games, Side side) =>
    games.where((game) => game.winner == side).length;

/// One line on [game], which has just ended; [played] are all finished ones.
String _progressLine(
  _Match match,
  PlayedGame game,
  Iterable<PlayedGame> played,
  int games,
  ({Duration elapsed, int done}) clock,
  int left,
) {
  final a = match.level.id, b = match.opponentName;
  final result = switch (game.winner) {
    Side.a => '$a won',
    Side.b => '$b won',
    null => 'nobody won',
  };
  final (:elapsed, :done) = clock;
  return 'game ${played.length} of $games · $result · '
      '$a ${_wins(played, Side.a)}–${_wins(played, Side.b)} $b · '
      '${durationText(elapsed)} so far · '
      'about ${estimateText(elapsed * (left / done))} left';
}

/// The summary of [games], which are all of the match, in order.
void _report(StringSink out, _Match match, List<PlayedGame> games) {
  final a = match.level.id, b = match.opponentName;
  // Side A's share of each deal. A game nobody won is half a win for both.
  double share(PlayedGame game) => switch (game.winner) {
    Side.a => .5,
    Side.b => 0,
    null => .25,
  };
  final shares = [
    for (var g = 0; g < games.length; g += 2)
      share(games[g]) + share(games[g + 1]),
  ];
  final mean = shares.fold(0.0, (a, b) => a + b) / shares.length;
  final (:lo, :hi) = dealInterval(shares);
  final nobody = games.where((game) => game.winner == null).length;

  String time(Side side) {
    final moves = games.fold(0, (sum, g) => sum + g.moves[side.index]);
    final micros = games.fold(0, (sum, g) => sum + g.micros[side.index]);
    if (moves == 0) return '–';
    final ms = (micros / moves / 1000).round();
    return ms == 0 ? '<1 ms' : '$ms ms';
  }

  final deals = shares.length;
  final details = match.opponentDetails;
  out
    ..writeln(
      '$a (${_details(match.level)}) vs '
      '$b${details == null ? '' : ' ($details)'}',
    )
    ..writeln(
      '${games.length} games: $deals ${deals == 1 ? 'deal' : 'deals'}, '
      'each played twice with seats swapped',
    )
    ..writeln(
      '$a won ${_wins(games, Side.a)} of ${games.length}: '
      '${_pct(mean)}% [${_pct(lo)}–${_pct(hi)}]',
    );
  if (nobody > 0) {
    out.writeln(
      '$nobody ${nobody == 1 ? 'game' : 'games'} without a winner after '
      '200 hands count half',
    );
  }
  out.writeln('time per move: $a ${time(Side.a)}, $b ${time(Side.b)}');
}

String _details(Level level) => '${level.network}, ${level.search}';

String _pct(double x) => (x * 100).toStringAsFixed(1);
