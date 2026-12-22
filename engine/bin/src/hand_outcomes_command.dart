// The hand outcomes command of bin/hand_outcomes.dart.
//
// Imports only the counting, not the whole package: the package needs the file
// this writes, which the shell has already emptied when the script starts.
import 'package:gin_engine/cli.dart';
import 'package:gin_engine/src/hand_outcomes.dart';

const _usage =
    'usage: dart run bin/hand_outcomes.dart --hands N --seed S '
    '> lib/src/careful_hand_outcomes.dart';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> handOutcomesCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'hands', 'seed'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final hands = int.tryParse(opts['hands'] ?? '');
  final seed = int.tryParse(opts['seed'] ?? '');
  if (hands == null || hands < 1 || seed == null) {
    err.writeln(_usage);
    return 64;
  }

  final counts = countHandOutcomes(hands: hands, seed: seed);
  out
    ..writeln('// Generated, do not edit. Made in engine/ by')
    ..writeln('//')
    ..writeln(
      '//   dart run bin/hand_outcomes.dart --hands $hands --seed $seed',
    )
    ..writeln('//       > lib/src/careful_hand_outcomes.dart')
    ..writeln()
    ..writeln("/// How often each result of a hand came up, Careful against")
    ..writeln("/// Careful: by points, positive if the dealer won, negative if")
    ..writeln('/// the other seat did, 0 for a drawn hand.')
    ..writeln('const Map<int, int> carefulHandOutcomes = {');
  counts.forEach((points, count) => out.writeln('  $points: $count,'));
  out.writeln('};');
  return 0;
}
