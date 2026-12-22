// The command of bin/cheat_values.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

const _usage =
    'usage: dart run bin/cheat_values.dart --in labels.jsonl --deals N '
    '[--step K --offset I]';

/// Values every legal move again with the opponent's real hand in every deal
/// (the stock still shuffled), the Teacher seeded with the line's seed. For
/// every [step]th line from [offset] of `--in`, writes the line to [out] with
/// `cheat` (the pick), `cheat_values` and `cheat_std_errors` added, so the
/// output is still a label file. Stops at the first bad line of `--in`, also
/// one it would skip. Returns the exit code.
Future<int> cheatValuesCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'in', 'deals', 'step', 'offset'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final input = opts['in'];
  final deals = int.tryParse(opts['deals'] ?? '');
  final step = int.tryParse(opts['step'] ?? '1');
  final offset = int.tryParse(opts['offset'] ?? '0');
  if (input == null ||
      deals == null ||
      deals < 2 ||
      step == null ||
      step < 1 ||
      offset == null ||
      offset < 0) {
    err.writeln(_usage);
    return 64;
  }
  try {
    await for (final p in readPositionLines(input, File(input).openRead())) {
      final at = p.number - 1;
      if (at < offset || (at - offset) % step != 0) continue;
      final s = p.state;
      final d = TeacherPlayer(
        seed: s.seed,
        deals: deals,
        opponentHand: s.hands[1 - s.turn],
      ).decideNow(viewFor(s, s.turn), p.legal);
      out.writeln(
        jsonEncode({
          ...p.fields,
          'cheat': d.action.id,
          'cheat_values': d.meta['values'],
          'cheat_std_errors': d.meta['std_errors'],
        }),
      );
    }
  } on FormatException catch (e) {
    err.writeln(e.message);
    return 1;
  }
  return 0;
}
