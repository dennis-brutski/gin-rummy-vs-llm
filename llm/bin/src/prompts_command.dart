// The prompts command of bin/prompts.dart.
import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

const _usage =
    'usage: dart run bin/prompts.dart --in positions.jsonl '
    '--out prompted.jsonl';

/// Runs the command with [args], writing normal output to [out] and errors
/// to [err]; returns the exit code.
Future<int> promptsCommand(
  List<String> args,
  StringSink out,
  StringSink err,
) async {
  final Map<String, String> opts;
  try {
    opts = parseOptions(args, {'in', 'out'});
  } on FormatException catch (e) {
    err
      ..writeln(e.message)
      ..writeln(_usage);
    return 64;
  }
  final inPath = opts['in'];
  final outPath = opts['out'];
  if (inPath == null || outPath == null) {
    err.writeln(_usage);
    return 64;
  }
  final input = File(inPath);
  if (!input.existsSync()) {
    err
      ..writeln('no file $inPath')
      ..writeln(_usage);
    return 64;
  }

  try {
    await writeLines(
      outPath,
      readPositionLines(inPath, input.openRead()).map(_prompted),
    );
  } on FormatException catch (e) {
    err.writeln('${e.message}. No file written.');
    return 1;
  }
  return 0;
}

/// The line of [p] with the prompt of its position added at the end.
String _prompted(PositionLine p) {
  final view = viewFor(p.state, p.state.turn);
  final prompt = buildPrompt(
    view,
    p.legal,
    mode: AnswerMode.score,
    shuffleSeed: shuffleSeedFor(p.state.seed, view),
  );
  return jsonEncode({
    ...p.fields,
    'prompt_version': promptVersionFor(withRules: true),
    'system': prompt.system,
    'user': prompt.user,
    'letters': [for (final a in prompt.order) a.id],
  });
}
