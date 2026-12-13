// Measures a local GGUF model on labelled positions, in score mode: the
// Teacher's highest value minus the value of the move it plays, in points,
// averaged over the positions and by kind of decision; then its fallbacks and
// seconds per decision. A fallback counts with the value of Greedy's move. The
// file needs the Teacher's values (the engine's positions.dart with --teacher).
//
//   dart run bin/value_lost.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf
//       --positions positions.jsonl --rules yes
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';

const _usage =
    'usage: dart run bin/value_lost.dart --model <path|url|hf://owner/repo/file.gguf> '
    '--positions file.jsonl [--rules yes|no]';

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
  final withRules = _rules[opts['rules'] ?? 'yes'];
  if (modelUri == null || path == null || withRules == null) {
    stderr.writeln(_usage);
    exitCode = 64;
    return;
  }
  // A wrong file stops here, before the model is loaded.
  final List<Map<String, Object?>> lines;
  try {
    lines = _read(path);
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 64;
    return;
  }

  stdout.writeln('loading $modelUri (the first run downloads it)');
  final client = await LlamadartClient.load(modelUri);
  final lost = <(DecisionKind, double)>[];
  final outcomes = <DecisionOutcome>[];
  try {
    for (final line in lines) {
      final s = stateFromPositionLine(line);
      final legal = [
        for (final id in line['legal']! as List) actionFromId(id as String),
      ];
      final values = {
        for (final MapEntry(:key, :value) in (line['values']! as Map).entries)
          key as String: value as num,
      };
      final llm = LlmPlayer(
        client: client,
        mode: AnswerMode.score,
        gameSeed: line['seed']! as int,
        withRules: withRules,
      );
      final d = await llm.decide(viewFor(s, s.turn), legal);
      final outcome = DecisionOutcome.of(d);
      outcomes.add(outcome);
      final played = outcome.fallback ? line['greedy']! as String : d.action.id;
      lost.add((decisionKindOf(s.phase, legal), valueLost(values, played)));
    }
  } finally {
    await client.dispose();
  }

  final stats = MoveStats(outcomes);
  stdout
    ..writeln(
      valueLostLine(
        '${client.model} (${AnswerMode.score.wire}, prompt '
        '${promptVersionFor(withRules: withRules)})',
        lost,
      ),
    )
    ..writeln('decisions ${stats.moves}  fallbacks ${stats.fallbacks}')
    ..writeln(
      'seconds per decision: mean ${_secs(stats.meanSeconds)}  '
      'p95 ${_secs(stats.p95Seconds)}',
    );
}

const _rules = {'yes': true, 'no': false};

String _secs(double x) => x.toStringAsFixed(2);

/// The decoded lines of the position file at [path], blank lines skipped.
///
/// Throws a [FormatException] with a message for a missing file, or one naming
/// the line for a line that is not a JSON object or has no Teacher `values`.
List<Map<String, Object?>> _read(String path) {
  final file = File(path);
  if (!file.existsSync()) throw FormatException('no file $path');
  final lines = <Map<String, Object?>>[];
  for (final (i, text) in file.readAsLinesSync().indexed) {
    if (text.trim().isEmpty) continue;
    final Object? line;
    try {
      line = jsonDecode(text);
    } on FormatException {
      throw FormatException('$path line ${i + 1}: not JSON');
    }
    if (line is! Map<String, Object?>) {
      throw FormatException('$path line ${i + 1}: not a JSON object');
    }
    if (line['values'] is! Map) {
      throw FormatException(
        '$path line ${i + 1}: no Teacher values; '
        'write the file with positions.dart --teacher',
      );
    }
    lines.add(line);
  }
  return lines;
}

Map<String, String> _parse(List<String> args) {
  const known = {'model', 'positions', 'rules'};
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
