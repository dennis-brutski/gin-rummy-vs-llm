// The prompts command of bin/prompts.dart.
import 'dart:convert';
import 'dart:io';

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
    opts = _parse(args);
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

  final file = File(outPath).openWrite();
  try {
    await for (final text
        in input
            .openRead()
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (text.trim().isEmpty) continue;
      file.writeln(_prompted(jsonDecode(text) as Map<String, Object?>));
    }
  } finally {
    await file.close();
  }
  return 0;
}

/// [line] with the prompt of its position added at the end.
String _prompted(Map<String, Object?> line) {
  final s = stateFromPositionLine(line);
  final view = viewFor(s, s.turn);
  final legal = [
    for (final id in line['legal']! as List) actionFromId(id as String),
  ];
  final prompt = buildPrompt(
    view,
    legal,
    mode: AnswerMode.score,
    shuffleSeed: shuffleSeedFor(line['seed']! as int, view),
  );
  return jsonEncode({
    ...line,
    'prompt_version': promptVersionFor(withRules: true),
    'system': prompt.system,
    'user': prompt.user,
    'letters': [for (final a in prompt.order) a.id],
  });
}

Map<String, String> _parse(List<String> args) {
  const known = {'in', 'out'};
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
