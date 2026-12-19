// Finds the positions of model A's own games where model B would play another
// move. Reads the `type: decision` records of match.dart decision logs (every
// --in file in order, other records skipped), rebuilds each position, skips
// positions with one legal action and drops a position whose line equals an
// earlier one. B scores each position in score mode; a position is kept when
// B's move differs from the record's. A fallback by B counts as no
// disagreement. The kept positions are written as the engine's
// own_positions.dart writes them, so label.dart reads the file unchanged.
//
// A record with a game seed kept for evaluation (9000000 or more), a missing
// field, or a `legal` that differs from the legal actions of its position stops
// the run with exit code 1 and no file, before the model is loaded.
//
//   dart run bin/disagreements.dart --model B.gguf
//       --in a-careful.jsonl,a-patient.jsonl --out disagreements.jsonl
//       --rules no [--device cpu|gpu]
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
    'usage: dart run bin/disagreements.dart '
    '--model <path|url|hf://owner/repo/file.gguf> '
    '--in decisions.jsonl[,more.jsonl,...] --out disagreements.jsonl '
    '[--rules yes|no] [--device cpu|gpu]\n'
    '--in takes one decision log or a comma-separated list of them.';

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
  final inputs = opts['in']?.split(',').where((p) => p.isNotEmpty).toList();
  final outPath = opts['out'];
  final withRules = _rules[opts['rules'] ?? 'yes'];
  final device = opts['device'] ?? 'cpu';
  final gpu = _devices[device];
  if (modelUri == null ||
      inputs == null ||
      inputs.isEmpty ||
      outPath == null ||
      withRules == null ||
      gpu == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }

  // A wrong log stops here, before the model is loaded.
  final positions = DecisionPositions();
  for (final input in inputs) {
    final file = File(input);
    if (!file.existsSync()) {
      stderr.writeln('no file $input');
      exitCode = 64;
      return;
    }
    final lines = file.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim().isEmpty) continue;
      try {
        positions.add(jsonDecode(lines[i]) as Map<String, Object?>);
        // Any bad record, whatever it throws, is reported by its line number.
        // ignore: avoid_catches_without_on_clauses
      } catch (e) {
        stderr.writeln(
          '$input line ${i + 1}: ${_message(e)}. No file written.',
        );
        exitCode = 1;
        return;
      }
    }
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
  final Disagreements result;
  try {
    result = await findDisagreements(
      positions.positions,
      client,
      withRules: withRules,
    );
  } finally {
    await client.dispose();
  }

  final out = File(outPath).openWrite();
  for (final line in result.lines) {
    out.writeln(line);
  }
  await out.close();

  final stats = result.stats;
  stdout
    ..writeln(
      '${client.model} on $device (${AnswerMode.score.wire}, prompt '
      '${promptVersionFor(withRules: withRules)})',
    )
    ..writeln(
      'records read ${positions.read}  positions scored ${result.scored}  '
      '(${positions.duplicates} duplicates dropped, '
      '${positions.single} with one legal action skipped)',
    )
    ..writeln(
      'disagreements ${result.total} | '
      '${[for (final k in DecisionKind.values) '${k.label} ${result.byKind[k]}'].join(' | ')}',
    )
    ..writeln('fallbacks ${stats.fallbacks}')
    ..writeln(
      'seconds per decision: mean ${_secs(stats.meanSeconds)}  '
      'p95 ${_secs(stats.p95Seconds)}',
    );
}

const _rules = {'yes': true, 'no': false};

const _devices = {'cpu': false, 'gpu': true};

String _secs(double x) => x.toStringAsFixed(2);

String _message(Object e) => switch (e) {
  FormatException(:final message) => message,
  ArgumentError(:final message) => '$message',
  _ => 'not a decision record ($e)',
};

Map<String, String> _parse(List<String> args) {
  const known = {'model', 'in', 'out', 'rules', 'device'};
  final opts = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--') || !known.contains(a.substring(2))) {
      throw FormatException('unknown argument "$a"');
    }
    if (i + 1 >= args.length) throw FormatException('missing value for $a');
    // A second --in would silently drop the first file.
    if (opts.containsKey(a.substring(2))) {
      throw FormatException('$a given more than once');
    }
    opts[a.substring(2)] = args[++i];
  }
  return opts;
}
