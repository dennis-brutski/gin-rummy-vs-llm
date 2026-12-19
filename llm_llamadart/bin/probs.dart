// Writes a local GGUF model's letter probabilities for the first positions of a
// prompted file (the llm package's bin/prompts.dart), in score mode, one line
// each: {"seed": …, "letters": [...], "probabilities": [...]}, in letter order.
// The same lines as train/probs.py, for train/compare_probs.py.
//
//   dart run bin/probs.dart --model base-F16.gguf --positions choose.prompted.jsonl
//       --rules no --count 100 --out llamadart.jsonl
//
// --device gpu runs the model on a GPU backend (Vulkan): faster, but GPU
// arithmetic can differ slightly from the CPU's, so a rare move may differ from
// the phone's. Use it for speed (game tests, value lost), not exact replays.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';
import 'package:llamadart/llamadart.dart' show LlamaUnsupportedException;

const _usage =
    'usage: dart run bin/probs.dart --model <path|url|hf://owner/repo/file.gguf> '
    '--positions prompted.jsonl --rules yes|no [--count 100] --out probs.jsonl '
    '[--device cpu|gpu]';

Future<void> main(List<String> args) async {
  final Map<String, String> opts;
  try {
    opts = _parse(args);
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln(_usage);
    exitCode = 64;
    return;
  }
  final modelUri = opts['model'];
  final path = opts['positions'];
  final outPath = opts['out'];
  final withRules = _rules[opts['rules']];
  final device = opts['device'] ?? 'cpu';
  final gpu = _devices[device];
  final count = int.tryParse(opts['count'] ?? '100');
  if (modelUri == null ||
      path == null ||
      outPath == null ||
      withRules == null ||
      gpu == null ||
      count == null ||
      count < 1) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  // A wrong file stops here, before the model is loaded.
  final List<_Position> positions;
  try {
    final file = File(path);
    if (!file.existsSync()) throw FormatException('no file $path');
    positions = _positionsFrom(path, file.readAsLinesSync(), count);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 64;
    return;
  }

  stdout.writeln('loading $modelUri on $device (the first run downloads it)');
  final LlamadartClient client;
  try {
    client = await LlamadartClient.load(modelUri, gpu: gpu);
  } on LlamaUnsupportedException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
    return;
  }
  stdout.writeln('backend: ${client.backend}');
  final out = File(outPath).openWrite();
  try {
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
      out.writeln(
        jsonEncode({
          'seed': p.seed,
          'letters': p.letters,
          'probabilities': [for (final id in p.letters) probabilities[id]],
        }),
      );
    }
  } finally {
    await out.close();
    await client.dispose();
  }
  stdout.writeln('${positions.length} positions: $outPath');
}

const _rules = {'yes': true, 'no': false};

const _devices = {'cpu': false, 'gpu': true};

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

Map<String, String> _parse(List<String> args) {
  const known = {'model', 'positions', 'rules', 'count', 'out', 'device'};
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--') || !known.contains(a.substring(2))) {
      throw FormatException('unknown argument "$a"');
    }
    if (i + 1 >= args.length) throw FormatException('missing value for $a');
    opts[a.substring(2)] = args[++i];
  }
  return opts;
}
