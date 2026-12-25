// The command of bin/search_games.dart.
import 'batcher.dart';
import 'record_games.dart';

const _usage =
    'usage: search_games NET GUESSER GAMES FIRST_SEED JOBS OUT_PREFIX\n'
    '  environment: FASTNET, and if wanted NET_DEVICE (cuda or cpu) with '
    'CARDNET, and WIN_TABLE';

/// Runs the command with [args] in the environment [env], writing normal
/// output to [out] and errors to [err]; returns the exit code.
Future<int> searchGamesCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  Map<String, String> env,
) => reportingErrors(err, _usage, () async {
  if (args.length != 6) throw const FormatException('6 arguments are needed');
  final [net, guesser, ..., prefix] = args;
  final [games, first, jobs] = [for (final a in args.sublist(2, 5)) number(a)];
  if (first + games > seedLimit) {
    throw FormatException('seeds must stay below $seedLimit');
  }
  if (jobs == 0) throw const FormatException('at least one job is needed');
  checkDevice(env);

  final nets = RecordingNets.load(net, guesser, env);
  await recordGames(
    nets,
    games: games,
    first: first,
    jobs: jobs,
    out: prefix,
    onGame: (r) {
      if (r.finished % 50 != 0 && r.finished != games) return;
      final left = r.took * ((games - r.finished) / r.finished);
      out.writeln(
        '${r.finished}/$games games, ${r.decisions} decisions, '
        '${r.searched} played out, ${minutes(r.took)} so far, '
        'about ${minutes(left)} left',
      );
    },
  );
  if (nets.batcher case final batcher?) {
    out.writeln('average batch: ${averageBatch(batcher.counts)} positions');
  }
  return 0;
});

/// Runs [work], or writes its error to [err] and returns the exit code for it:
/// 64, with [usage], for a [FormatException].
Future<int> reportingErrors(
  StringSink err,
  String usage,
  Future<int> Function() work,
) async {
  try {
    return await work();
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(usage);
    return 64;
  } on RangeError {
    rethrow; // A mistake in the program, not a file that does not load.
  } on ArgumentError catch (e) {
    err.writeln(e);
    return 1;
  } on StateError catch (e) {
    err.writeln(e.message);
    return 1;
  }
}

/// [text] as a whole number from 0 on, or a [FormatException].
int number(String text) => switch (int.tryParse(text)) {
  final n? when n >= 0 => n,
  _ => throw FormatException('"$text" is not a whole number from 0 on'),
};

String minutes(Duration d) =>
    '${(d.inMilliseconds / Duration.millisecondsPerMinute).toStringAsFixed(1)} '
    'min';

int averageBatch(BatchCounts counts) =>
    counts.batches == 0 ? 0 : (counts.rows / counts.batches).round();
