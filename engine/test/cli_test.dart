import 'dart:io';

import 'package:gin_engine/cli.dart';
import 'package:test/test.dart';

import '../bin/src/evaluate_command.dart';

void main() {
  group('parseOptions', () {
    Matcher refuses(String message) =>
        throwsA(isA<FormatException>().having((e) => e.message, 'm', message));

    test('gives the value of each option', () {
      expect(parseOptions(['--in', 'a', '--out', '--b'], {'in', 'out', 'x'}), {
        'in': 'a',
        'out': '--b',
      });
    });

    test('refuses an unknown name and a missing value', () {
      expect(
        () => parseOptions(['--x', '1'], {'in'}),
        refuses('unknown argument "--x"'),
      );
      expect(
        () => parseOptions(['in', '1'], {'in'}),
        refuses('unknown argument "in"'),
      );
      expect(
        () => parseOptions(['--in'], {'in'}),
        refuses('missing value for --in'),
      );
    });

    test('refuses an option given twice, naming it', () {
      expect(
        () => parseOptions(['--in', 'a', '--in', 'a'], {'in'}),
        refuses('--in given more than once'),
      );
    });
  });

  group('writeLines', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('write_lines'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('writes each line as it comes', () async {
      final path = '${dir.path}/out';
      await writeLines(path, Stream.fromIterable(['a', 'b']));
      expect(File(path).readAsStringSync(), 'a\nb\n');
    });

    test('leaves no file after an error, and passes it on', () async {
      final path = '${dir.path}/out';
      Stream<String> lines() async* {
        yield 'a';
        throw const FormatException('bad');
      }

      await expectLater(writeLines(path, lines()), throwsFormatException);
      expect(File(path).existsSync(), isFalse);
    });
  });

  test('an engine tool stops at an option given twice', () async {
    final out = StringBuffer();
    final err = StringBuffer();
    final code = await evaluateCommand(
      ['--players', 'greedy,random', '--games', '1', '--games', '2'],
      out,
      err,
    );
    expect(code, 64);
    expect('$out', isEmpty);
    expect('$err', startsWith('--games given more than once\nusage: '));
  });
}
