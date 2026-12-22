// The probs command of llm_llamadart's bin/probs.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import '../client.dart';
import '../prompt.dart';
import 'local_model.dart';

const _usage =
    'usage: dart run bin/probs.dart --model <path|url|hf://owner/repo/file.gguf> '
    '--positions prompted.jsonl --rules yes|no [--count 100] --out probs.jsonl '
    '[--device cpu|gpu]';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; opens the model with [open]. Returns the exit code.
Future<int> probsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  OpenModel open,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {
      'model',
      'positions',
      'rules',
      'count',
      'out',
      'device',
    });
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final modelUri = opts['model'];
  final path = opts['positions'];
  final outPath = opts['out'];
  final withRules = rulesValues[opts['rules']];
  final device = opts['device'] ?? 'cpu';
  final count = int.tryParse(opts['count'] ?? '100');
  if (modelUri == null ||
      path == null ||
      outPath == null ||
      withRules == null ||
      !deviceValues.containsKey(device) ||
      count == null ||
      count < 1) {
    err.writeln(_usage);
    return 64;
  }
  // A wrong file stops here, before the model is loaded.
  final List<_Position> positions;
  try {
    final file = File(path);
    if (!file.existsSync()) throw FormatException('no file $path');
    positions = _positionsFrom(path, file.readAsLinesSync(), count);
  } on FormatException catch (e) {
    err.writeln(e.message);
    return 64;
  }

  return withModel(
    modelUri,
    (client) async {
      await withOutput(outPath, (file) async {
        for (final p in positions) {
          final reply = await client.complete(
            LlmRequest(
              prompt: Prompt(
                system: withRules ? p.system : '',
                user: p.user,
                order: [for (final id in p.letters) actionFromId(id)],
              ),
              mode: AnswerMode.score,
              seed: p.seed,
            ),
          );
          final probabilities = reply.probabilities!;
          file.writeln(
            jsonEncode({
              'seed': p.seed,
              'letters': p.letters,
              'probabilities': [for (final id in p.letters) probabilities[id]],
            }),
          );
        }
      });
      out.writeln('${positions.length} positions: $outPath');
      return 0;
    },
    open: open,
    device: device,
    out: out,
    err: err,
  );
}

final class _Position {
  _Position(this.seed, this.system, this.user, this.letters);

  final int seed;
  final String system;
  final String user;
  final List<String> letters;
}

/// The first [count] positions of [lines], blank lines skipped. Throws a
/// [FormatException] naming the line for one without `seed`, `system`, `user`
/// or `letters`, or with a letter that is no action id.
List<_Position> _positionsFrom(String path, List<String> lines, int count) {
  final positions = <_Position>[];
  for (var i = 0; i < lines.length && positions.length < count; i++) {
    if (lines[i].trim().isEmpty) continue;
    final where = '$path line ${i + 1}';
    final Object? line;
    try {
      line = jsonDecode(lines[i]);
    } on FormatException {
      throw FormatException('$where: not JSON');
    }
    if (line
        case {
          'seed': final int seed,
          'system': final String system,
          'user': final String user,
          'letters': final List<Object?> letters,
        }
        when letters.isNotEmpty && letters.every((l) => l is String)) {
      final ids = letters.cast<String>();
      for (final id in ids) {
        try {
          actionFromId(id);
        } on FormatException {
          throw FormatException('$where: "$id" is no action id');
        }
      }
      positions.add(_Position(seed, system, user, List.unmodifiable(ids)));
    } else {
      throw FormatException(
        '$where: needs seed, system, user and letters (a prompted file)',
      );
    }
  }
  if (positions.isEmpty) throw FormatException('$path: no positions');
  return positions;
}
