// The disagreements command of llm_llamadart's bin/disagreements.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import '../disagreements.dart';
import '../prompt.dart';
import 'local_model.dart';

const _usage =
    'usage: dart run bin/disagreements.dart '
    '--model <path|url|hf://owner/repo/file.gguf> '
    '--in decisions.jsonl[,more.jsonl,...] --out disagreements.jsonl '
    '[--rules yes|no] [--device cpu|gpu]\n'
    '--in takes one decision log or a comma-separated list of them.';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; opens the model with [open]. Returns the exit code.
Future<int> disagreementsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  OpenModel open,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'model', 'in', 'out', 'rules', 'device'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final modelUri = opts['model'];
  final inputs = opts['in']?.split(',').where((p) => p.isNotEmpty).toList();
  final outPath = opts['out'];
  final withRules = rulesValues[opts['rules'] ?? 'yes'];
  final device = opts['device'] ?? 'cpu';
  if (modelUri == null ||
      inputs == null ||
      inputs.isEmpty ||
      outPath == null ||
      withRules == null ||
      !deviceValues.containsKey(device)) {
    err.writeln(_usage);
    return 64;
  }

  // A wrong log stops here, before the model is loaded.
  final positions = DecisionPositions();
  for (final input in inputs) {
    final file = File(input);
    if (!file.existsSync()) {
      err.writeln('no file $input');
      return 64;
    }
    final lines = file.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim().isEmpty) continue;
      try {
        positions.add(jsonDecode(lines[i]) as Map<String, Object?>);
        // Any bad record, whatever it throws, is reported by its line number.
        // ignore: avoid_catches_without_on_clauses
      } catch (e) {
        err.writeln('$input line ${i + 1}: ${_message(e)}. No file written.');
        return 1;
      }
    }
  }

  return withModel(
    modelUri,
    (client) async {
      final result = await findDisagreements(
        positions.positions,
        client,
        withRules: withRules,
      );
      await withOutput(
        outPath,
        (file) async => result.lines.forEach(file.writeln),
      );

      final stats = result.stats;
      out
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
      return 0;
    },
    open: open,
    device: device,
    out: out,
    err: err,
  );
}

String _secs(double x) => x.toStringAsFixed(2);

String _message(Object e) => switch (e) {
  FormatException(:final message) => message,
  ArgumentError(:final message) => '$message',
  _ => 'not a decision record ($e)',
};
