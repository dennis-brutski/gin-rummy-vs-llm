// The net_data command of bin/net_data.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/hand_guess.dart';

const _usage = 'usage: dart run bin/net_data.dart labelled.jsonl out.jsonl';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> netDataCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  // SPIKE: a third argument, the weights of a guessing network for netFeatures.
  NetWeights? guess;
  if (args.length == 3) {
    try {
      guess = NetWeights.load(
        args[2],
        inputs: guessInputs,
        outputs: guessOutputs,
      );
    } on ArgumentError {
      // Not guess weights: the usage below.
    }
  }
  if (args.length != 2 && guess == null) {
    err.writeln(_usage);
    return 64;
  }
  final file = File(args[1]).openWrite();
  var n = 0;
  await for (final text in File(
    args[0],
  ).openRead().transform(utf8.decoder).transform(const LineSplitter())) {
    if (text.isEmpty) continue;
    final line = jsonDecode(text) as Map<String, Object?>;
    final s = stateFromPositionLine(line);
    final legal = (line['legal']! as List).cast<String>();
    final x = netFeatures(viewFor(s, s.turn), [
      for (final id in legal) actionFromId(id),
    ], guess: guess);
    final values = line['values']! as Map;
    final errors = line['std_errors']! as Map;
    final outputs = [for (final id in legal) netActionIndex(actionFromId(id))];
    if (outputs.toSet().length != outputs.length) {
      throw StateError('two legal moves share an output: $legal');
    }
    file.writeln(
      jsonEncode({
        'i': [
          for (var k = 0; k < x.length; k++)
            if (x[k] != 0) k,
        ],
        'f': [
          for (final v in x)
            if (v != 0) v,
        ],
        'a': outputs,
        'v': [for (final id in legal) values[id]],
        'se': [for (final id in legal) errors[id]],
      }),
    );
    n++;
  }
  await file.close();
  out.writeln('$n positions');
  return 0;
}
