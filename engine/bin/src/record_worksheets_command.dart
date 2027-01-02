// The command of bin/record_worksheets.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/move_facts.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'batcher.dart';
import 'duration_text.dart';
import 'fast_net.dart';
import 'record_games.dart';
import 'search_games_command.dart';
import 'search_player.dart';
import 'worksheet_hand.dart';

const _usage =
    'usage: record_worksheets NET GUESSER GAMES FIRST_SEED JOBS OUT.jsonl '
    '[JUDGE_EVERY]\n'
    '  Every JUDGE_EVERY-th real decision of a game also gets the chances of '
    'all legal moves.\n'
    '  Also writes OUT.positions.jsonl, in the format of positions.dart.\n'
    '  environment: FASTNET, and if wanted NET_DEVICE (cuda or cpu) with '
    'CARDNET';

const _ending = '.jsonl';

/// A game stops after this many hands, like those of `record_games.dart`: two
/// players could draw hands for ever.
const _mostHands = 200;

/// Runs the command with [args] in the environment [env], writing normal
/// output to [out] and errors to [err]; returns the exit code.
///
/// Each candidate is played out on [deals] deals, each move of a judged
/// decision on [judgeDeals].
Future<int> recordWorksheetsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  Map<String, String> env, {
  int deals = 960,
  int judgeDeals = 2000,
}) => reportingErrors(err, _usage, () async {
  if (args.length != 6 && args.length != 7) {
    throw const FormatException('6 or 7 arguments are needed');
  }
  final [net, guesser, ..._] = args;
  final [games, first, jobs] = [for (final a in args.sublist(2, 5)) number(a)];
  final path = args[5];
  final judgeEvery = args.length == 7 ? number(args[6]) : null;
  if (jobs == 0) throw const FormatException('at least one job is needed');
  if (judgeEvery == 0) {
    throw const FormatException('JUDGE_EVERY must be at least 1');
  }
  if (!path.endsWith(_ending)) {
    throw FormatException('"$path" does not end in $_ending');
  }

  final nets = RecordingNets.load(net, guesser, env);
  final recorder = _Recorder(
    library: nets.library.path,
    playing: nets.playing.address,
    guessing: nets.guessing.address,
    batcher: nets.batcher?.address,
    deals: deals,
    judgeDeals: judgeDeals,
    judgeEvery: judgeEvery,
  );
  final base = path.substring(0, path.length - _ending.length);
  final hands = _PartFile(path);
  final positions = _PartFile('$base.positions$_ending');
  final workers = [
    for (var job = 0; job < jobs; job++) Workers(1, recorder.play),
  ];
  final watch = Stopwatch()..start();
  var next = 0, written = 0, finished = 0, decisions = 0, leftOut = 0;
  // Finished games that wait for one before them.
  final waiting = <int, WorksheetGame?>{};

  Future<void> keepPlaying(Workers<int, WorksheetGame?> worker) async {
    while (next < games) {
      final n = next++;
      final game = (await worker.answers([first + n])).single;
      waiting[n] = game;
      while (waiting.containsKey(written)) {
        final ready = waiting.remove(written++);
        if (ready == null) continue;
        hands.writeLines(ready.hands);
        positions.writeLines(ready.positions);
      }
      finished++;
      game == null ? leftOut++ : decisions += game.decisions;
      final took = watch.elapsed;
      final left = took * ((games - finished) / finished);
      out.writeln(
        '$finished/$games games, $decisions real decisions, '
        '${durationText(took)} so far, about ${estimateText(left)} left',
      );
    }
  }

  try {
    await Future.wait(workers.map(keepPlaying), eagerError: true);
    hands.finish();
    positions.finish();
  } finally {
    await Future.wait([for (final worker in workers) worker.stop()]);
    hands.discard();
    positions.discard();
  }
  out.writeln('$leftOut of $games games left out: too many moves in a hand');
  return 0;
});

/// The moves a player compares at a real decision, and its chance to win after
/// each; of [all] moves for a judge.
typedef JudgeMoves = JudgedMoves Function(
  SeatKnowledge seen,
  List<Action> legal, {
  required bool all,
});

/// What a game gives the files: the [hands] by hand and seat, the [positions]
/// by move, and how many real [decisions] it had.
typedef WorksheetGame = ({
  List<String> hands,
  List<String> positions,
  int decisions,
});

/// The game with [seed] between [players], by seat; every [judgeEvery]-th real
/// decision, if given, is judged on all moves too, and only those are then
/// positions. Null if a hand has more than [mostMoves] moves: two players can
/// take each other's discards for very long.
WorksheetGame? playWorksheets(
  int seed,
  List<JudgeMoves> players, {
  int? judgeEvery,
  int mostMoves = 150,
}) {
  final lines = <String>[], positions = <String>[];
  var decisions = 0;
  var s = newGame(seed);
  while (s.phase != Phase.gameOver && s.handNo <= _mostHands) {
    final hands = [for (var seat = 0; seat < 2; seat++) WorksheetHand(s, seat)];
    while (!s.isHandOver) {
      final view = viewFor(s, s.turn);
      final legal = legalActions(s);
      JudgedMoves? sheet, judge;
      if (isRealDecision(view, legal)) {
        decisions++;
        final seen = SeatKnowledge.of(view);
        sheet = players[s.turn](seen, legal, all: false);
        if (judgeEvery != null && decisions % judgeEvery == 0) {
          judge = players[s.turn](seen, legal, all: true);
        }
        if (judgeEvery == null || judge != null) {
          positions.add(_positionLine(s, legal, judge ?? sheet));
        }
      }
      final move = sheet == null ? _plainMove(legal) : _best(sheet);
      final after = apply(s, move);
      if (after.history.length > mostMoves) return null;
      for (final hand in hands) {
        hand.add(s, move, after, sheet: sheet, judge: judge);
      }
      s = after;
    }
    lines.addAll([
      for (final hand in hands)
        if (hand.hasSheet) jsonEncode(hand.toJson()),
    ]);
    if (s.phase == Phase.handOver) s = nextHand(s);
  }
  return (hands: lines, positions: positions, decisions: decisions);
}

/// The move where there is nothing to think about: gin, or not to take the
/// face-up card.
Action _plainMove(List<Action> legal) =>
    legal.whereType<BigGin>().firstOrNull ??
    legal.whereType<Gin>().firstOrNull ??
    legal.firstWhere((a) => a is DrawStock || a is PassUpcard);

/// The move with the highest chance, the first one on a tie.
Action _best(JudgedMoves judged) {
  var best = 0;
  for (var i = 1; i < judged.moves.length; i++) {
    if (judged.chances[i] > judged.chances[best]) best = i;
  }
  return judged.moves[best];
}

/// Position [s] as `positionJson` writes it, with the chances of [judged] in
/// percent as values. A legal move not among them is far below all others.
String _positionLine(GameState s, List<Action> legal, JudgedMoves judged) {
  final values = {
    for (final (i, move) in judged.moves.indexed)
      move.id: judged.chances[i] * 100,
  };
  final unplayed = values.values.reduce((a, b) => a < b ? a : b) - 1000;
  return jsonEncode({
    ...jsonDecode(positionJson(s, legal)) as Map<String, Object?>,
    'values': {for (final a in legal) a.id: values[a.id] ?? unplayed},
    'std_errors': {for (final a in legal) a.id: 0},
  });
}

/// Plays games in an isolate. It gets the networks by address, so that all
/// isolates share the weights, and opens them when it plays its first game.
final class _Recorder {
  _Recorder({
    required this.library,
    required this.playing,
    required this.guessing,
    required this.batcher,
    required this.deals,
    required this.judgeDeals,
    required this.judgeEvery,
  });

  final String library;
  final int playing;
  final int guessing;
  final int? batcher;
  final int deals;
  final int judgeDeals;
  final int? judgeEvery;

  late final _library = NativeLibrary(library);
  late final _net = FastNet.at(_library, playing);
  late final _guesser = FastNet.at(
    _library,
    guessing,
    inputs: dealInputs,
    outputs: dealOutputs,
  );
  late final PlayOut _playOut = switch (batcher) {
    final address? => Batcher.at(_library, address).playOut,
    null => _net.playOut,
  };

  WorksheetGame? play(int seed) => playWorksheets(seed, [
    for (var seat = 0; seat < 2; seat++) _judgeOf(seed * 2 + seat),
  ], judgeEvery: judgeEvery);

  JudgeMoves _judgeOf(int seed) {
    final player = SearchPlayer(
      net: _net,
      guesser: _guesser,
      playOut: _playOut,
      winChances: WinChances.neural,
      seed: seed,
    );
    return (seen, legal, {required all}) {
      final moves = all ? legal : player.candidates(seen, legal, least: 2);
      final seed = player.dealSeed(seen.view);
      final (:chances, :forecasts) = player.playedOut(
        seen,
        legal,
        moves,
        deals: all ? judgeDeals : deals,
        // Other deals for the judge: the seeds of the players are below 2^32.
        seed: all ? seed + (1 << 32) : seed,
      );
      return (moves: moves, chances: chances, forecasts: forecasts);
    };
  }
}

/// A file written under another name until it is complete.
final class _PartFile {
  _PartFile(this.path)
    : _file = File('$path.part').openSync(mode: FileMode.write);

  final String path;
  final RandomAccessFile _file;
  var _open = true;

  void writeLines(List<String> lines) {
    for (final line in lines) {
      _file.writeStringSync('$line\n');
    }
  }

  /// Gives the complete file its name.
  void finish() {
    _close();
    File(_file.path).renameSync(path);
  }

  /// Deletes the file unless it is finished.
  void discard() {
    if (!_open) return;
    _close();
    File(_file.path).deleteSync();
  }

  void _close() {
    _open = false;
    _file.closeSync();
  }
}
