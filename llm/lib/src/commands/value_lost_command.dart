// The value_lost command of llm_llamadart's bin/value_lost.dart.
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';

import '../llm_player.dart';
import '../move_stats.dart';
import '../prompt.dart';
import 'local_model.dart';

const _usage =
    'usage: dart run bin/value_lost.dart --model <path|url|hf://owner/repo/file.gguf> '
    '--positions file.jsonl [--rules yes|no] [--device cpu|gpu]';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; opens the model with [open]. Returns the exit code.
Future<int> valueLostCommand(
  List<String> args,
  StringSink out,
  StringSink err,
  OpenModel open,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'model', 'positions', 'rules', 'device'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final modelUri = opts['model'];
  final path = opts['positions'];
  final withRules = rulesValues[opts['rules'] ?? 'yes'];
  final device = opts['device'] ?? 'cpu';
  if (modelUri == null ||
      path == null ||
      withRules == null ||
      !deviceValues.containsKey(device)) {
    err.writeln(_usage);
    return 64;
  }
  // A wrong file stops here, before the model is loaded.
  final List<Map<String, Object?>> lines;
  try {
    final file = File(path);
    if (!file.existsSync()) throw FormatException('no file $path');
    lines = labelledPositionsFrom(path, file.readAsLinesSync());
  } on FormatException catch (e) {
    err.writeln(e.message);
    return 64;
  }

  return withModel(
    modelUri,
    (client) async {
      final lost = <(DecisionKind, double)>[];
      final outcomes = <DecisionOutcome>[];
      for (final line in lines) {
        final s = stateFromPositionLine(line);
        final legal = legalOf(line);
        final values = valuesOf(line);
        final llm = LlmPlayer(
          client: client,
          mode: AnswerMode.score,
          gameSeed: line['seed']! as int,
          withRules: withRules,
        );
        final d = await llm.decide(viewFor(s, s.turn), legal);
        final outcome = DecisionOutcome.of(d);
        outcomes.add(outcome);
        final played = outcome.fallback
            ? line['greedy']! as String
            : d.action.id;
        lost.add((decisionKindOf(s.phase, legal), valueLost(values, played)));
      }

      final stats = MoveStats(outcomes);
      out
        ..writeln(
          valueLostLine(
            '${client.model} on $device (${AnswerMode.score.wire}, prompt '
            '${promptVersionFor(withRules: withRules)})',
            lost,
          ),
        )
        ..writeln('decisions ${stats.moves}  fallbacks ${stats.fallbacks}')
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
