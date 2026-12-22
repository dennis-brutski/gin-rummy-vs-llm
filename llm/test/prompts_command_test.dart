import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

import '../bin/src/prompts_command.dart';
import 'support/fake_client.dart';

/// What the command wrote and its exit code.
typedef CommandResult = ({int exitCode, String stdout, String stderr});

Future<CommandResult> run(List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await promptsCommand(args, out, err);
  return (exitCode: code, stdout: '$out', stderr: '$err');
}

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
  expect(r.exitCode, 0, reason: r.stderr);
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
        positionJson(
          s,
          legal,
          teacher: i < 2 ? (seed) => TeacherPlayer(seed: seed, deals: 2) : null,
        ),
    ];
    final lines = await prompted(input);
    expect(lines, hasLength(input.length));
    for (var i = 0; i < input.length; i++) {
      final out = jsonDecode(lines[i]) as Map<String, Object?>;
      expect(out.keys.toList().sublist(out.length - 4), newKeys);
      expect(out['prompt_version'], 'v2');
      for (final k in newKeys) {
        out.remove(k);
      }
      expect(jsonEncode(out), input[i]);
    }
  });

  test('passes on a field it does not know', () async {
    final (s, legal) = (await decisions()).first;
    final fields = jsonDecode(positionJson(s, legal)) as Map<String, Object?>;
    final lines = await prompted([
      jsonEncode({...fields, 'extra': 7}),
    ]);
    expect((jsonDecode(lines.single) as Map)['extra'], 7);
  });

  test('a bad line stops the run with its number and no file', () async {
    final dir = await Directory.systemTemp.createTemp('prompts');
    addTearDown(() => dir.delete(recursive: true));
    final (s, legal) = (await decisions()).first;
    final input = File('${dir.path}/in.jsonl')
      ..writeAsStringSync('${positionJson(s, legal)}\n{}\n');
    final out = File('${dir.path}/out.jsonl');
    final r = await run(['--in', input.path, '--out', out.path]);
    expect(r.exitCode, 1);
    expect(r.stderr, contains('${input.path} line 2: missing field'));
    expect(out.existsSync(), isFalse);
  });

  // The one test that starts a script: main hands its arguments to the
  // command and passes its output and exit code through.
  test('the prompts script runs the command', () async {
    final dir = await Directory.systemTemp.createTemp('prompts');
    addTearDown(() => dir.delete(recursive: true));
    final (s, legal) = (await decisions()).first;
    final input = File('${dir.path}/in.jsonl')
      ..writeAsStringSync('${positionJson(s, legal)}\n');
    final viaScript = File('${dir.path}/script.jsonl');
    final viaCommand = File('${dir.path}/command.jsonl');
    final wrong = ['--in', input.path];
    final [ok, bad] = await Future.wait([
      for (final args in [
        ['--in', input.path, '--out', viaScript.path],
        wrong,
      ])
        Process.run(Platform.resolvedExecutable, ['bin/prompts.dart', ...args]),
    ]);
    final r = await run(['--in', input.path, '--out', viaCommand.path]);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(ok.exitCode, 0, reason: '${ok.stderr}');
    expect(ok.stdout, '');
    expect(ok.stderr, '');
    expect(await viaScript.readAsLines(), await viaCommand.readAsLines());
    expect(bad.exitCode, 64);
    expect(bad.stderr, (await run(wrong)).stderr);
    expect(bad.stderr, contains('usage: dart run bin/prompts.dart'));
  });

  test('an option given twice stops with the usage and exit code 64', () async {
    final r = await run(['--in', 'a', '--in', 'b', '--out', 'c']);
    expect(r.exitCode, 64);
    expect(r.stderr, startsWith('--in given more than once\nusage: '));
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
