import 'dart:io';

import 'package:test/test.dart';

import '../bin/src/label_command.dart';
import '../bin/src/positions_command.dart';

const commands = {
  'positions.dart': positionsCommand,
  'label.dart': labelCommand,
};

/// What a command wrote and its exit code.
typedef CommandResult = ({int exitCode, String stdout, String stderr});

Future<CommandResult> run(String script, List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await commands[script]!(args, out, err);
  return (exitCode: code, stdout: '$out', stderr: '$err');
}

void main() {
  // Three of the four commands run the Teacher on 40 positions; beside
  // the other test files they can need more than the default 30 s.
  test(
    'the same labels as positions.dart, for any number of jobs',
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
      final dir = await Directory.systemTemp.createTemp('label');
      addTearDown(() => dir.delete(recursive: true));
      final plain = '${dir.path}/plain.jsonl';
      final taught = '${dir.path}/taught.jsonl';
      // Every job plays 16 games per batch: 4 jobs play enough for 40.
      const train = [
        '--set', 'train', '--count', '40', '--seed', '1', '--jobs', '4', //
      ];
      for (final (args, out) in [
        (<String>[], plain),
        (['--teacher', '2'], taught),
      ]) {
        final r = await run('positions.dart', [
          ...train,
          ...args,
          '--out',
          out,
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
      }
      final expected = await File(taught).readAsLines();
      expect(expected, hasLength(40));
      for (final jobs in [1, 4]) {
        final out = File('${dir.path}/$jobs.jsonl');
        final r = await run('label.dart', [
          '--in', plain, '--teacher', '2', '--jobs', '$jobs', //
          '--out', out.path,
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        expect(await out.readAsLines(), expected);
        expect(r.stderr, contains('40 positions'));
        expect(r.stderr, contains('offer a knock or gin'));
      }
    },
  );

  test('a bad line stops the run with its number', () async {
    final dir = await Directory.systemTemp.createTemp('label');
    addTearDown(() => dir.delete(recursive: true));
    final plain = '${dir.path}/plain.jsonl';
    final r0 = await run('positions.dart', [
      '--set', 'train', '--count', '3', '--seed', '1', '--jobs', '1', //
      '--out', plain,
    ]);
    expect(r0.exitCode, 0, reason: r0.stderr);
    final first = (await File(plain).readAsLines()).first;
    final input = File('${dir.path}/bad.jsonl')
      ..writeAsStringSync('$first\n{}\n');
    final out = File('${dir.path}/out.jsonl');
    final r = await run('label.dart', [
      '--in', input.path, '--teacher', '2', '--out', out.path, //
    ]);
    expect(r.exitCode, 1);
    expect(r.stderr, contains('line 2'));
    expect(out.existsSync(), isFalse);
  });

  test('a line whose legal actions are wrong stops the run', () async {
    final dir = await Directory.systemTemp.createTemp('label');
    addTearDown(() => dir.delete(recursive: true));
    final plain = '${dir.path}/plain.jsonl';
    final r0 = await run('positions.dart', [
      '--set', 'train', '--count', '3', '--seed', '1', '--jobs', '1', //
      '--out', plain,
    ]);
    expect(r0.exitCode, 0, reason: r0.stderr);
    final lines = await File(plain).readAsLines();
    final broken = lines[2].replaceFirst('"legal":[', '"legal":["pass",');
    expect(broken, isNot(lines[2]));
    final input = File('${dir.path}/bad.jsonl')
      ..writeAsStringSync('${lines[0]}\n${lines[1]}\n$broken\n');
    final out = File('${dir.path}/out.jsonl');
    final r = await run('label.dart', [
      '--in', input.path, '--teacher', '2', '--out', out.path, //
    ]);
    expect(r.exitCode, 1);
    expect(r.stderr, contains('line 3'));
    expect(out.existsSync(), isFalse);
  });

  test('--teacher must be at least 2', () async {
    final dir = await Directory.systemTemp.createTemp('label');
    addTearDown(() => dir.delete(recursive: true));
    final input = File('${dir.path}/in.jsonl')..writeAsStringSync('');
    final out = File('${dir.path}/out.jsonl');
    for (final teacher in ['1', 'x']) {
      final r = await run('label.dart', [
        '--in', input.path, '--teacher', teacher, '--out', out.path, //
      ]);
      expect(r.exitCode, 64, reason: teacher);
      expect(r.stderr, contains('usage: dart run bin/label.dart'));
      expect(out.existsSync(), isFalse);
    }
  });
}
