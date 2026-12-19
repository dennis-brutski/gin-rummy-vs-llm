// SPIKE (throwaway): turns labelled positions into the small network's inputs
// for train/net/train_net.py. One JSON line per position: `i` and `f`, the
// indices and values of the inputs that are not 0; `a`, the output of each
// legal move; `v` and `se`, the Teacher's values and standard errors in the
// same order.
//
//   dart run bin/net_data.dart labelled.jsonl net-data.jsonl
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

Future<void> main(List<String> args) async {
  if (args.length != 2) {
    stderr.writeln(
      'usage: dart run bin/net_data.dart labelled.jsonl out.jsonl',
    );
    exitCode = 64;
    return;
  }
  final out = File(args[1]).openWrite();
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
    ]);
    final values = line['values']! as Map;
    final errors = line['std_errors']! as Map;
    final outputs = [for (final id in legal) netActionIndex(actionFromId(id))];
    if (outputs.toSet().length != outputs.length) {
      throw StateError('two legal moves share an output: $legal');
    }
    out.writeln(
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
  await out.close();
  stdout.writeln('$n positions');
}
