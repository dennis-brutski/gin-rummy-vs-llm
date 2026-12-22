import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/cheat_values_command.dart';

void main() {
  test('adds the real-hand pick, values and errors to every line', () async {
    final dir = await Directory.systemTemp.createTemp('cheat');
    addTearDown(() => dir.delete(recursive: true));
    final input = File('${dir.path}/in.jsonl');
    final lines = [for (var s = 1; s <= 3; s++) await positionLine(s)];
    await input.writeAsString('${lines.join('\n')}\n');

    final out = StringBuffer();
    final err = StringBuffer();
    final code = await cheatValuesCommand(
      ['--in', input.path, '--deals', '4'],
      out,
      err,
    );
    expect(code, 0, reason: '$err');
    final written = const LineSplitter().convert('$out');
    expect(written, hasLength(3));
    for (final (i, text) in written.indexed) {
      final line = jsonDecode(text) as Map<String, Object?>;
      final before = jsonDecode(lines[i]) as Map<String, Object?>;
      for (final key in before.keys) {
        expect(jsonEncode(line[key]), jsonEncode(before[key]), reason: key);
      }
      final legal = (line['legal']! as List).cast<String>();
      expect(legal, contains(line['cheat']));
      expect((line['cheat_values']! as Map).keys.toSet(), legal.toSet());
      expect((line['cheat_std_errors']! as Map).keys.toSet(), legal.toSet());
    }
  });

  test('every step-th line from offset', () async {
    final dir = await Directory.systemTemp.createTemp('cheat');
    addTearDown(() => dir.delete(recursive: true));
    final input = File('${dir.path}/in.jsonl');
    final lines = [for (var s = 1; s <= 3; s++) await positionLine(s)];
    await input.writeAsString('${lines.join('\n')}\n');
    final out = StringBuffer();
    final code = await cheatValuesCommand(
      ['--in', input.path, '--deals', '2', '--step', '2', '--offset', '1'],
      out,
      StringBuffer(),
    );
    expect(code, 0);
    final written = const LineSplitter().convert('$out');
    expect(written, hasLength(1));
    expect((jsonDecode(written.single) as Map)['seed'], 2);
  });

  test('missing --in or --deals is a usage error', () async {
    final err = StringBuffer();
    expect(await cheatValuesCommand(['--deals', '4'], StringBuffer(), err), 64);
    expect('$err', contains('usage'));
  });
}
