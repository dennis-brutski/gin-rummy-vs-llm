// The self-play command of bin/self_play.dart.
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/win_chances.dart';

import 'fast_net.dart';
import 'options.dart';

/// What only the critic sees, after the inputs of the network: the opponent's
/// hand (52), its deadwood, and whether the player deals.
const criticExtras = 54;

/// What one job's games came to.
typedef _Tally = ({int wins, int games, int hands, int decisions, int endless});

Future<int> selfPlayCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {
      'net',
      'opponents',
      'games',
      'seed',
      'out',
      'jobs',
    });
  } on FormatException catch (e) {
    err.writeln(e.message);
    return 64;
  }
  final net = opts['net'];
  final opponents = (opts['opponents'] ?? 'self').split(',');
  final games = int.tryParse(opts['games'] ?? '');
  final seed = int.tryParse(opts['seed'] ?? '1');
  final jobs = int.tryParse(opts['jobs'] ?? '${Platform.numberOfProcessors}');
  if (net == null || games == null || seed == null || jobs == null) {
    err.writeln('needs --net and --games; numbers must be whole');
    return 64;
  }

  final live = stderr.hasTerminal;
  final clock = Stopwatch()..start();
  final progress = ReceivePort();
  var done = 0;
  final counting = progress.take(games).forEach((_) {
    done++;
    if (live && (done % 20 == 0 || done == games)) {
      final rate = done / (clock.elapsedMilliseconds / 1000);
      stderr.write('\r  playing $done/$games games, ${rate.round()}/s   ');
    }
  });
  final tallies = await Future.wait([
    for (var job = 0; job < jobs; job++)
      _job((
        net: net,
        opponents: opponents,
        games: games,
        seed: seed,
        out: opts['out'],
        job: job,
        jobs: jobs,
        progress: progress.sendPort,
      )),
  ]);
  await counting;
  progress.close();
  // Clears the counter, so that the caller's line takes its place.
  if (live) stderr.write('\r${' ' * 60}\r');

  int sum(int Function(_Tally t) of) => tallies.fold(0, (a, t) => a + of(t));
  out.writeln(
    jsonEncode({
      'wins': sum((t) => t.wins),
      // Without the endless ones.
      'games': games - sum((t) => t.endless),
      'endless': sum((t) => t.endless),
      'hands': sum((t) => t.hands),
      'decisions': sum((t) => t.decisions),
      'seconds': clock.elapsedMilliseconds / 1000,
    }),
  );
  return 0;
}

typedef _Job = ({
  String net,
  List<String> opponents,
  int games,
  int seed,
  String? out,
  int job,
  int jobs,
  SendPort progress,
});

/// [_play] in its own isolate; a function of its own, so that the closure
/// captures nothing else.
Future<_Tally> _job(_Job job) => Isolate.run(() => _play(job));

_Tally _play(_Job job) {
  final training = job.out != null;
  final nets = <String, List<double> Function(Float64List)>{};
  List<double> Function(Float64List) load(String path) =>
      nets.putIfAbsent(path, () {
        final net = NetWeights.fromBytes(File(path).readAsBytesSync());
        // In native code if env FASTNET names the library, several times as fast.
        return Platform.environment.containsKey('FASTNET')
            ? FastNet(net).forward
            : net.forward;
      });
  final me = load(job.net);
  final careful = CarefulPlayer();
  final record = _Record();
  var wins = 0;
  var hands = 0;
  var endless = 0;

  for (var i = job.job; i < job.games; i += job.jobs) {
    final n = job.opponents.length;
    final name = job.opponents[i % n];
    final round = i ~/ n;
    final mySeat = round % 2;
    final gameSeed = training ? job.seed + i : job.seed + round ~/ 2;
    final random = Random(gameSeed);
    final self = name == 'self';
    final other = self
        ? me
        : name == 'careful'
        ? null
        : load(name);

    var s = newGame(gameSeed);
    final seats = [_SeatHand(), _SeatHand()];
    while (true) {
      final legal = legalActions(s);
      final view = viewFor(s, s.turn);
      // Two players can take each other's discards for ever.
      if (view.history.length > 150) {
        endless++;
        break;
      }
      final weights = s.turn == mySeat ? me : other;
      final Action action;
      if (weights == null) {
        action = careful.decideNow(view, legal).action;
      } else if (legal.length == 1) {
        action = legal.single;
      } else {
        final x = netFeatures(view, legal);
        final scores = weights(x);
        final moves = [for (final a in legal) netActionIndex(a)];
        final (pick, logChance) = _choose([
          for (final m in moves) scores[m],
        ], training ? random : null);
        action = legal[pick];
        if (training && (self || s.turn == mySeat)) {
          seats[s.turn].add(
            x,
            opponentHand: cardsToBits(s.hands[1 - s.turn]),
            deals: s.dealer == s.turn,
            moves: moves,
            move: moves[pick],
            logChance: logChance,
          );
        }
      }
      final before = s;
      s = apply(s, action);
      if (s.phase != Phase.handOver && s.phase != Phase.gameOver) continue;

      hands++;
      for (var seat = 0; seat < 2; seat++) {
        record.addHand(seats[seat], _gain(before, s, seat));
        seats[seat] = _SeatHand();
      }
      if (s.phase == Phase.gameOver || s.handNo >= 200) break;
      s = nextHand(s);
    }
    if (s.phase == Phase.gameOver && s.lastHand!.winner == mySeat) wins++;
    job.progress.send(null);
  }
  if (training) {
    File('${job.out}/${job.job}.bin').writeAsBytesSync(record.toBytes());
  }
  return (
    wins: wins,
    games: job.games,
    hands: hands,
    decisions: record.decisions,
    endless: endless,
  );
}

/// How much the hand raised the chance of [seat] to win the game, −1 to 1.
double _gain(GameState before, GameState after, int seat) {
  int chance(List<int> scores, int dealer) => WinChances.careful.steps(
    mine: scores[seat],
    theirs: scores[1 - seat],
    dealing: dealer == seat,
  );
  return (chance(after.scores, 1 - before.dealer) -
          chance(before.scores, before.dealer)) /
      WinChances.certain;
}

/// The index picked from the softmax of [scores] and the log of its chance;
/// the highest if [random] is null.
(int, double) _choose(List<double> scores, Random? random) {
  final top = scores.reduce(max);
  if (random == null) return (scores.indexOf(top), 0);
  final weights = [for (final s in scores) exp(s - top)];
  final total = weights.fold(0.0, (a, b) => a + b);
  var left = random.nextDouble() * total;
  var pick = 0;
  while (pick < weights.length - 1 && left >= weights[pick]) {
    left -= weights[pick++];
  }
  return (pick, scores[pick] - top - log(total));
}

/// The decisions of one seat in the hand being played.
final class _SeatHand {
  final inputCounts = <int>[];
  final inputs = <int>[];
  final values = <double>[];
  final moveCounts = <int>[];
  final moves = <int>[];
  final picked = <int>[];
  final logChances = <double>[];

  void add(
    Float64List x, {
    required int opponentHand,
    required bool deals,
    required List<int> moves,
    required int move,
    required double logChance,
  }) {
    final start = inputs.length;
    void put(int at, double value) {
      if (value == 0) return;
      inputs.add(at);
      values.add(value);
    }

    for (var i = 0; i < x.length; i++) {
      put(i, x[i]);
    }
    for (var rest = opponentHand; rest != 0; rest &= rest - 1) {
      put(netInputs + (rest & -rest).bitLength - 1, 1);
    }
    put(netInputs + 52, deadwoodOf(opponentHand) / 100);
    put(netInputs + 53, deals ? 1 : 0);
    inputCounts.add(inputs.length - start);
    moveCounts.add(moves.length);
    this.moves.addAll(moves);
    picked.add(move);
    logChances.add(logChance);
  }
}

/// The decisions of many hands: each seat's of one hand in a row, the last one
/// with the hand's result.
final class _Record {
  final _all = _SeatHand();
  final _gains = <double>[];
  final _last = <int>[];

  int get decisions => _gains.length;

  void addHand(_SeatHand hand, double gain) {
    final n = hand.picked.length;
    if (n == 0) return;
    _all.inputCounts.addAll(hand.inputCounts);
    _all.inputs.addAll(hand.inputs);
    _all.values.addAll(hand.values);
    _all.moveCounts.addAll(hand.moveCounts);
    _all.moves.addAll(hand.moves);
    _all.picked.addAll(hand.picked);
    _all.logChances.addAll(hand.logChances);
    for (var i = 0; i < n; i++) {
      _gains.add(i == n - 1 ? gain : 0);
      _last.add(i == n - 1 ? 1 : 0);
    }
  }

  /// Three uint32 counts (decisions, inputs, legal moves), then the arrays in
  /// the order that `read` in train/net/self_play.py takes them.
  Uint8List toBytes() {
    final bytes = BytesBuilder(copy: false);
    void add(TypedData data) => bytes.add(Uint8List.sublistView(data));
    add(
      Uint32List.fromList([decisions, _all.inputs.length, _all.moves.length]),
    );
    add(Float32List.fromList(_all.values));
    add(Float32List.fromList(_all.logChances));
    add(Float32List.fromList(_gains));
    add(Uint16List.fromList(_all.inputs));
    add(Uint16List.fromList(_all.inputCounts));
    add(Uint8List.fromList(_all.moves));
    add(Uint8List.fromList(_all.moveCounts));
    add(Uint8List.fromList(_all.picked));
    add(Uint8List.fromList(_last));
    return bytes.takeBytes();
  }
}
