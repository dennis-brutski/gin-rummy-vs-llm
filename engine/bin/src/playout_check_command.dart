// The command of bin/playout_check.dart.
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

import 'fast_net.dart';
import 'playouts.dart';
import 'record_games.dart';
import 'search_games_command.dart';

const _usage =
    'usage: playout_check same NET [SECONDS]\n'
    '       playout_check speed NET GUESSER [SECONDS] [JOBS]\n'
    '  environment: FASTNET, CARDNET and NET_DEVICE (cuda or cpu), and if '
    'wanted WIN_TABLE';

/// The games of both checks start here: far from the seeds of the rounds.
const _firstSeed = 16000060;

/// Runs the command with [args] in the environment [env], writing normal
/// output to [out] and errors to [err]; returns the exit code.
Future<int> playoutCheckCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  Map<String, String> env,
) => reportingErrors(err, _usage, () async {
  if (env['NET_DEVICE'] == null) {
    throw const FormatException('NET_DEVICE must be set');
  }
  int seconds(String? text, int otherwise) =>
      switch (number(text ?? '$otherwise')) {
        0 => throw const FormatException('at least one second is needed'),
        final n => n,
      };
  switch (args) {
    case ['same', final net] || ['same', final net, _]:
      final time = seconds(args.elementAtOrNull(2), 60);
      return _same(net, Duration(seconds: time), out, env);
    case ['speed', final net, final guesser, ...final more]
        when more.length <= 2:
      final time = seconds(more.elementAtOrNull(0), 60);
      final jobs = switch (more.elementAtOrNull(1)) {
        final text? => number(text),
        null => 4 * Platform.numberOfProcessors,
      };
      if (jobs == 0) throw const FormatException('at least one job is needed');
      return _speed(net, guesser, Duration(seconds: time), jobs, out, env);
    default:
      throw const FormatException('unknown arguments');
  }
});

/// Whether [same] of [all] playouts are enough: at least 99.5%. Rounding on
/// the card differs a little, so a few go another way.
bool enoughTheSame(int same, int all) => all > 0 && same * 1000 >= all * 995;

int _same(String net, Duration time, StringSink out, Map<String, String> env) {
  final native = FastNet(nativeLibraryOf(env), NetWeights.load(net));
  final batcher = batcherOf(native, env)!;
  var same = 0, all = 0, positions = 0;
  final watch = Stopwatch()..start();
  for (final p in playoutPositions(firstSeed: _firstSeed, deals: 60)) {
    final one = native.playOut(p.state, p.hands, p.stocks, p.moves);
    final other = batcher.playOut(p.state, p.hands, p.stocks, p.moves);
    for (var i = 0; i < one.length; i += 2) {
      if (one[i] == other[i] && one[i + 1] == other[i + 1]) same++;
      all++;
    }
    positions++;
    if (watch.elapsed >= time) break;
  }
  final enough = enoughTheSame(same, all);
  out.writeln(
    '${(100 * same / all).toStringAsFixed(2)}% of $all playouts from '
    '$positions positions have the same moves on ${env['NET_DEVICE']}: '
    '${enough ? 'good' : 'FAILED, at least 99.5% are needed'}',
  );
  return enough ? 0 : 1;
}

Future<int> _speed(
  String net,
  String guesser,
  Duration time,
  int jobs,
  StringSink out,
  Map<String, String> env,
) async {
  final nets = RecordingNets.load(net, guesser, env);
  final ways = [
    (
      name: 'processor, one playout after the other',
      nets: nets.withoutBatcher,
      jobs: Platform.numberOfProcessors,
    ),
    (name: '${env['NET_DEVICE']}, side by side', nets: nets, jobs: jobs),
  ];
  final recordings = <Recording>[];
  for (final way in ways) {
    recordings.add(
      await recordGames(
        way.nets,
        games: seedLimit - _firstSeed,
        first: _firstSeed,
        jobs: way.jobs,
        limit: time,
      ),
    );
  }

  // Most games are cut off, so count decisions, and turn them into games by
  // how many the finished ones had.
  final finished = recordings.fold(0, (sum, r) => sum + r.finished);
  final searched = recordings.fold(0, (sum, r) => sum + r.searched);
  if (searched == 0) {
    throw StateError('no game was finished: give it more seconds');
  }
  String share(Duration part, Duration whole) =>
      '${(100 * part.inMicroseconds / whole.inMicroseconds).round()}%';
  for (final (i, r) in recordings.indexed) {
    final perHour =
        r.playedOut /
        (searched / finished) *
        (Duration.microsecondsPerHour / r.took.inMicroseconds);
    out
      ..writeln('${ways[i].name}, ${ways[i].jobs} jobs:')
      ..writeln(
        '  ${perHour.round()} games per hour (${r.finished} finished, '
        '${r.playedOut} decisions played out in ${r.took.inSeconds} s)',
      )
      ..writeln(
        '  guessing hands: ${share(r.guessing, r.working)} of the jobs\' time',
      );
  }
  final counts = nets.batcher!.counts;
  out
    ..writeln('  average batch: ${averageBatch(counts)} positions')
    ..writeln(
      '  network: busy ${share(counts.busy, recordings.last.took)} of the time',
    );
  return 0;
}
