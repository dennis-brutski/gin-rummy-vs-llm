import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

import 'support/fake_client.dart';

Future<ProcessResult> run(List<String> args) =>
    Process.run(Platform.resolvedExecutable, ['bin/prompts.dart', ...args]);

const newKeys = ['prompt_version', 'system', 'user', 'letters'];

/// 10 decisions of the training games with seeds 1 and 2.
Future<List<(GameState, List<Action>)>> decisions() async => [
  ...await trainingCandidates(1),
  ...await trainingCandidates(2),
].take(10).toList();

/// Writes [inputLines] to a file, runs the command on it and returns its
/// output lines.
Future<List<String>> prompted(List<String> inputLines) async {
  final dir = await Directory.systemTemp.createTemp('prompts');
  addTearDown(() => dir.delete(recursive: true));
  final input = File('${dir.path}/in.jsonl');
  await input.writeAsString(inputLines.map((l) => '$l\n').join());
  final output = File('${dir.path}/out.jsonl');
  final r = await run(['--in', input.path, '--out', output.path]);
  expect(r.exitCode, 0, reason: '${r.stderr}');
  return output.readAsLines();
}

void main() {
  test('the prompt is the one LlmPlayer sends', () async {
    final ds = await decisions();
    expect(ds, hasLength(10));
    final lines = await prompted([
      for (final (s, legal) in ds) positionJson(s, legal),
    ]);
    expect(lines, hasLength(ds.length));
    for (final (i, (s, legal)) in ds.indexed) {
      final client = FakeLlmClient(['A']);
      await LlmPlayer(
        client: client,
        mode: AnswerMode.score,
        gameSeed: s.seed,
      ).decide(viewFor(s, s.turn), legal);
      final request = client.requests.first;
      final out = jsonDecode(lines[i]) as Map<String, Object?>;
      expect(out['system'], request.prompt.system);
      expect(out['user'], request.prompt.user);
      expect(out['letters'], request.choices);
    }
  });

  test('keeps the input', () async {
    final ds = await decisions();
    final input = [
      for (final (i, (s, legal)) in ds.indexed)
        // With and without Teacher values.
        positionJson(s, legal, teacherDeals: i < 2 ? 2 : null),
    ];
    final lines = await prompted(input);
    expect(lines, hasLength(input.length));
    for (var i = 0; i < input.length; i++) {
      final out = jsonDecode(lines[i]) as Map<String, Object?>;
      expect(out.keys.toList().sublist(out.length - 4), newKeys);
      expect(out['prompt_version'], 'v3');
      for (final k in newKeys) {
        out.remove(k);
      }
      expect(jsonEncode(out), input[i]);
    }
  });

  test('wrong arguments', () async {
    final dir = await Directory.systemTemp.createTemp('prompts');
    addTearDown(() => dir.delete(recursive: true));
    final input = File('${dir.path}/in.jsonl');
    await input.writeAsString('');
    final out = '${dir.path}/out.jsonl';
    for (final args in [
      ['--out', out],
      ['--in', input.path],
      ['--in', '${dir.path}/missing.jsonl', '--out', out],
    ]) {
      final r = await run(args);
      expect(r.exitCode, 64, reason: '$args');
      expect(r.stderr, contains('usage: dart run bin/prompts.dart'));
    }
  });
}
