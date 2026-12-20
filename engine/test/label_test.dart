import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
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
  teacherByNameTests();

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

void teacherByNameTests() {
  test(
    '--teacher takes a Teacher by name; a number N is teacher:N',
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
      final dir = await Directory.systemTemp.createTemp('label');
      addTearDown(() => dir.delete(recursive: true));
      const train = [
        '--set', 'train', '--count', '20', '--seed', '1', '--jobs', '2', //
      ];
      Future<List<String>> positions(List<String> args) async {
        final out = '${dir.path}/p${args.join()}.jsonl';
        final r = await run('positions.dart', [
          ...train,
          ...args,
          '--out',
          out,
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        return File(out).readAsLines();
      }

      final plain = '${dir.path}/plain.jsonl';
      await File(plain).writeAsString('${(await positions([])).join('\n')}\n');
      Future<List<String>> label(String teacher) async {
        final out = '${dir.path}/l$teacher.jsonl';
        final r = await run('label.dart', [
          '--in', plain, '--teacher', teacher, '--jobs', '2', //
          '--out', out,
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        return File(out).readAsLines();
      }

      final byNumber = await positions(['--teacher', '2']);
      expect(await positions(['--teacher', 'teacher:2']), byNumber);
      expect(await label('2'), byNumber);
      expect(await label('teacher:2'), byNumber);
      expect(await label('teacher:2:2'), byNumber);
    },
  );

  test(
    'a Teacher with options labels with its own values, for any jobs',
    timeout: const Timeout(Duration(minutes: 3)),
    () async {
      final dir = await Directory.systemTemp.createTemp('label');
      addTearDown(() => dir.delete(recursive: true));
      final plain = '${dir.path}/plain.jsonl';
      // The first 100 training positions have 2 where end80 knocks and
      // Careful's formula would not.
      final r0 = await run('positions.dart', [
        '--set', 'train', '--count', '100', '--seed', '1', '--jobs', '4', //
        '--out', plain,
      ]);
      expect(r0.exitCode, 0, reason: r0.stderr);
      final positions = [
        for (final line in await File(plain).readAsLines())
          stateFromPositionLine(jsonDecode(line) as Map<String, Object?>),
      ];
      const options = CarefulOptions(endKnockAt: 80);
      final outputs = <List<String>>[];
      for (final jobs in [1, 4]) {
        final out = '${dir.path}/$jobs.jsonl';
        final r = await run('label.dart', [
          '--in', plain, '--teacher', 'teacher:2+end80', //
          '--jobs', '$jobs', '--out', out,
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        outputs.add(await File(out).readAsLines());
      }
      expect(outputs[1], outputs[0]);

      // Positions near the end where Careful's formula would not knock.
      var endKnocks = 0;
      for (final (i, s) in positions.indexed) {
        final line = jsonDecode(outputs[0][i]) as Map<String, Object?>;
        final view = viewFor(s, s.turn);
        final legal = legalActions(s);
        final own = TeacherPlayer(
          seed: s.seed,
          deals: 2,
          options: options,
        ).decideNow(view, legal);
        expect(line['teacher'], own.action.id);
        expect(line['values'], own.meta['values']);
        expect(line['std_errors'], own.meta['std_errors']);
        final careful = CarefulPlayer(readsOpponent: false);
        final carefulEnd = CarefulPlayer(
          readsOpponent: false,
          options: options,
        );
        if (s.scores.any((score) => score >= 80) &&
            careful.decideNow(view, legal).action !=
                carefulEnd.decideNow(view, legal).action) {
          endKnocks++;
        }
      }
      expect(endKnocks, greaterThan(0));
    },
  );

  test('--teacher refuses all but a Teacher', () async {
    final dir = await Directory.systemTemp.createTemp('label');
    addTearDown(() => dir.delete(recursive: true));
    final input = File('${dir.path}/in.jsonl')..writeAsStringSync('');
    final out = File('${dir.path}/out.jsonl');
    for (final teacher in [
      'careful', 'greedy', 'careful+end80', 'teacher:1', 'teacher+end0', '1', //
    ]) {
      for (final (script, args) in [
        ('label.dart', ['--in', input.path]),
        ('positions.dart', ['--set', 'train', '--count', '1']),
      ]) {
        final r = await run(script, [
          ...args, '--teacher', teacher, '--out', out.path, //
        ]);
        expect(r.exitCode, 64, reason: '$script $teacher');
        expect(r.stderr, contains('usage: dart run bin/$script'));
        expect(r.stderr, contains('teacher:640:2+end80'));
        expect(out.existsSync(), isFalse);
      }
    }
  });
}
