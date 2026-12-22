// The net_data command of bin/net_data.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

const _usage = 'usage: dart run bin/net_data.dart labelled.jsonl out.jsonl';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> netDataCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  if (args.length != 2) {
    err.writeln(_usage);
    return 64;
  }
  final [input, path] = args;
  var n = 0;
  try {
    await writeLines(
      path,
      readPositionLines(
        input,
        File(input).openRead(),
        labels: Labels.valuesAndErrors,
      ).map((p) {
        n++;
        return _netLine(p);
      }),
    );
  } on FormatException catch (e) {
    err.writeln('${e.message}. No file written.');
    return 1;
  }
  out.writeln('$n positions');
  return 0;
}

/// The network's inputs and the labels of the legal moves of [p].
String _netLine(PositionLine p) {
  final x = netFeatures(viewFor(p.state, p.state.turn), p.legal);
  final outputs = [for (final a in p.legal) netActionIndex(a)];
  if (outputs.toSet().length != outputs.length) {
    throw StateError('two legal moves share an output: ${p.legal}');
  }
  return jsonEncode({
    'i': [
      for (var k = 0; k < x.length; k++)
        if (x[k] != 0) k,
    ],
    'f': [
      for (final v in x)
        if (v != 0) v,
    ],
    'a': outputs,
    // In the order of the legal moves.
    'v': [...p.values!.values],
    'se': [...p.stdErrors!.values],
  });
}
