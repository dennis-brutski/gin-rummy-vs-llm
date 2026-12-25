import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'batcher.dart';
import 'fast_net.dart';
import 'search_player.dart';

/// A record is this many float32: the inputs; per output the chance to win
/// after that move (0 to 1), -1 if legal but not played out, -2 if not legal;
/// the output the search chose; the game's seed.
const recordLength = netInputs + netOutputs + 2;

/// Seeds must stay below this to be exact as a float32.
const seedLimit = 1 << 24;

/// The networks and tables the games are played with, loaded once for all
/// isolates.
final class RecordingNets {
  /// Loads the networks at [net] and [guesser]. The environment [env] names
  /// the libraries (`FASTNET`, `CARDNET`), the table of `WIN_TABLE` (without
  /// it, Careful's), and with `NET_DEVICE`, `cuda` or `cpu`, where the network
  /// plays playouts out side by side; without it, `play_out` does it alone.
  ///
  /// Throws a [FormatException] if [env] makes no sense, an [ArgumentError] if
  /// a file does not load and a [StateError] if the device does not work.
  factory RecordingNets.load(
    String net,
    String guesser,
    Map<String, String> env,
  ) {
    final library = nativeLibraryOf(env);
    final playing = FastNet(library, NetWeights.load(net));
    return RecordingNets._(
      library,
      playing,
      FastNet(
        library,
        NetWeights.load(guesser, inputs: dealInputs, outputs: dealOutputs),
        inputs: dealInputs,
        outputs: dealOutputs,
      ),
      batcherOf(playing, env),
      switch (env['WIN_TABLE']) {
        final path? => readWinTable(path),
        null => WinChances.careful,
      },
    );
  }

  RecordingNets._(
    this.library,
    this.playing,
    this.guessing,
    this.batcher,
    this.winChances,
  );

  /// The same, with `play_out` alone.
  RecordingNets get withoutBatcher =>
      RecordingNets._(library, playing, guessing, null, winChances);

  final NativeLibrary library;
  final FastNet playing;
  final FastNet guessing;

  /// Null if `NET_DEVICE` is not set.
  final Batcher? batcher;
  final WinChances winChances;
}

/// The library `FASTNET` names in [env].
NativeLibrary nativeLibraryOf(Map<String, String> env) => NativeLibrary(
  env['FASTNET'] ??
      (throw const FormatException(
        'FASTNET must name the library built from bin/native/playout.rs',
      )),
);

/// The batcher for [net] on the `NET_DEVICE` of [env]; null if it is not set.
Batcher? batcherOf(FastNet net, Map<String, String> env) {
  checkDevice(env);
  final device = env['NET_DEVICE'];
  if (device == null) return null;
  final path = env['CARDNET'];
  if (path == null) {
    throw const FormatException(
      'with NET_DEVICE, CARDNET must name the library built from '
      'bin/native/card.cpp',
    );
  }
  return Batcher.card(net, path, device);
}

/// Throws a [FormatException] if the `NET_DEVICE` of [env] is unknown.
void checkDevice(Map<String, String> env) {
  final device = env['NET_DEVICE'];
  if (device != null && device != 'cuda' && device != 'cpu') {
    throw FormatException('NET_DEVICE must be cuda or cpu, not "$device"');
  }
}

/// The table at [path]: JSON, how often a hand brought the dealer how many
/// points (negative: the other seat), as [WinChances] takes them.
WinChances readWinTable(String path) {
  final json = jsonDecode(File(path).readAsStringSync());
  return WinChances({
    for (final MapEntry(:key, :value) in (json as Map<String, dynamic>).entries)
      int.parse(key): value as int,
  });
}

/// What was recorded: the [finished] games (one that two players would play
/// for ever counts, without decisions) and the decisions in them, and of all
/// games, also those the time limit cut off, the decisions [playedOut].
/// [guessing] is the time of all isolates in the guessing network, of
/// [working] in all.
typedef Recording = ({
  int finished,
  int decisions,
  int searched,
  int playedOut,
  Duration guessing,
  Duration working,
  Duration took,
});

typedef _Job = ({
  String library,
  int playing,
  int guessing,
  int? batcher,
  WinChances winChances,
  String? out,
  int job,
  DateTime? until,
  SendPort toMain,
});

/// A game's end, or the time limit in it.
typedef _Game = ({bool finished, int decisions, int searched});
typedef _Times = ({Duration guessing, Duration working});

/// Plays the [games] from seed [first] on in [jobs] isolates and writes every
/// decision with a choice to the files `[out]-JOB.bin`; nothing without [out].
/// With a [limit] it stops after that time, in the middle of games.
Future<Recording> recordGames(
  RecordingNets nets, {
  required int games,
  required int first,
  required int jobs,
  String? out,
  Duration? limit,
  void Function(Recording soFar)? onGame,
}) async {
  final watch = Stopwatch()..start();
  var finished = 0, decisions = 0, searched = 0, playedOut = 0;
  var guessing = Duration.zero, working = Duration.zero;
  Recording soFar() => (
    finished: finished,
    decisions: decisions,
    searched: searched,
    playedOut: playedOut,
    guessing: guessing,
    working: working,
    took: watch.elapsed,
  );

  var next = 0, left = jobs;
  final done = Completer<void>();
  final port = ReceivePort();
  port.listen((message) {
    switch (message) {
      // An isolate asks for its next game.
      case final SendPort isolate:
        isolate.send(next < games ? first + next++ : null);
      case final _Game game:
        playedOut += game.searched;
        if (!game.finished) return;
        finished++;
        decisions += game.decisions;
        searched += game.searched;
        onGame?.call(soFar());
      case final _Times times:
        guessing += times.guessing;
        working += times.working;
        if (--left == 0) done.complete();
    }
  });
  final until = limit == null ? null : DateTime.now().add(limit);
  await Future.wait([
    for (var job = 0; job < jobs; job++)
      _inIsolate((
        library: nets.library.path,
        playing: nets.playing.address,
        guessing: nets.guessing.address,
        batcher: nets.batcher?.address,
        winChances: nets.winChances,
        out: out,
        job: job,
        until: until,
        toMain: port.sendPort,
      )),
  ], eagerError: true);
  // The last messages may come after the isolates' ends.
  await done.future;
  port.close();
  return soFar();
}

// A function of its own, so that the isolate gets nothing but the job.
Future<void> _inIsolate(_Job job) => Isolate.run(() => _work(job));

Future<void> _work(_Job job) async {
  final library = NativeLibrary(job.library);
  final playing = FastNet.at(library, job.playing);
  final guesser = FastNet.at(
    library,
    job.guessing,
    inputs: dealInputs,
    outputs: dealOutputs,
  );
  final playOut = switch (job.batcher) {
    final address? => Batcher.at(library, address).playOut,
    null => playing.playOut,
  };
  final file = switch (job.out) {
    final out? => File('$out-${job.job}.bin').openSync(mode: FileMode.write),
    null => null,
  };
  final watch = Stopwatch()..start();
  var guessing = Duration.zero;
  final inbox = ReceivePort();
  final seeds = StreamIterator(inbox);
  while (true) {
    job.toMain.send(inbox.sendPort);
    await seeds.moveNext();
    final seed = seeds.current as int?;
    if (seed == null) break;
    final players = [
      for (var seat = 0; seat < 2; seat++)
        SearchPlayer(
          net: playing,
          guesser: guesser,
          playOut: playOut,
          winChances: job.winChances,
          seed: seed * 2 + seat,
        ),
    ];
    final (:game, :records) = _playGame(seed, players, job.until);
    file?.writeFromSync(records);
    for (final player in players) {
      guessing += player.guessing.elapsed;
    }
    job.toMain.send(game);
    if (!game.finished) break;
  }
  inbox.close();
  file?.closeSync();
  job.toMain.send((guessing: guessing, working: watch.elapsed));
}

({_Game game, Uint8List records}) _playGame(
  int seed,
  List<SearchPlayer> players,
  DateTime? until,
) {
  final block = BytesBuilder(copy: false);
  var decisions = 0, searched = 0;
  ({_Game game, Uint8List records}) end({required bool finished}) => (
    game: (finished: finished, decisions: decisions, searched: searched),
    records: block.takeBytes(),
  );
  var s = newGame(seed);
  while (s.phase != Phase.gameOver && s.handNo < 200) {
    if (s.phase == Phase.handOver) {
      s = nextHand(s);
      continue;
    }
    if (until != null && DateTime.now().isAfter(until)) {
      return end(finished: false);
    }
    final view = viewFor(s, s.turn);
    // Two players can take each other's discards for very long: leave such a
    // game out.
    if (view.history.length > 150) {
      block.clear();
      decisions = searched = 0;
      break;
    }
    // The network has big gin as gin.
    final legal = legalActions(s).where((a) => a is! BigGin).toList();
    final (:move, :chances) = players[s.turn].search(
      SeatKnowledge.of(view),
      legal,
    );
    if (legal.length > 1) {
      block.add(_record(view, legal, move, chances, seed));
      decisions++;
      if (chances.isNotEmpty) searched++;
    }
    s = apply(s, move);
  }
  return end(finished: true);
}

Uint8List _record(
  PlayerView view,
  List<Action> legal,
  Action move,
  Map<int, double> chances,
  int seed,
) {
  final record = Float32List(recordLength)
    ..setAll(0, netFeatures(view, legal))
    ..fillRange(netInputs, netInputs + netOutputs, -2);
  for (final action in legal) {
    final output = netActionIndex(action);
    record[netInputs + output] = chances[output] ?? -1;
  }
  record[recordLength - 2] = netActionIndex(move).toDouble();
  record[recordLength - 1] = seed.toDouble();
  return Uint8List.sublistView(record);
}
