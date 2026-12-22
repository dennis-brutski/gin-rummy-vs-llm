import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/net_data_command.dart';
import '../bin/src/positions_command.dart';

void main() {
  late Directory dir;
  setUpAll(() => dir = Directory.systemTemp.createTempSync('net_data'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  test('writes the inputs and the legal moves of each position', () async {
    final labelled = '${dir.path}/labelled.jsonl';
    final err = StringBuffer();
    final code = await positionsCommand(
      [
        '--set', 'train', '--count', '6', '--seed', '1', '--jobs', '1', //
        '--teacher', '2', '--out', labelled,
      ],
      StringBuffer(),
      err,
    );
    expect(code, 0, reason: '$err');

    final path = '${dir.path}/net.jsonl';
    final out = StringBuffer();
    expect(await netDataCommand([labelled, path], out, err), 0);
    expect('$out', contains('6 positions'));

    final inputs = await File(labelled).readAsLines();
    final outputs = await File(path).readAsLines();
    expect(outputs, hasLength(inputs.length));
    for (var n = 0; n < inputs.length; n++) {
      final line = jsonDecode(inputs[n]) as Map<String, Object?>;
      final s = readPositionLine(
        inputs[n],
        path: labelled,
        number: n + 1,
      ).state;
      final ids = (line['legal']! as List).cast<String>();
      final legal = [for (final id in ids) actionFromId(id)];
      final x = netFeatures(viewFor(s, s.turn), legal);
      final written = jsonDecode(outputs[n]) as Map<String, Object?>;
      expect(written.keys, unorderedEquals(['i', 'f', 'a', 'v', 'se']));
      expect(written['i'], [
        for (var k = 0; k < netInputs; k++)
          if (x[k] != 0) k,
      ]);
      expect(written['f'], [
        for (final v in x)
          if (v != 0) v,
      ]);
      expect(written['a'], [for (final a in legal) netActionIndex(a)]);
      final values = line['values']! as Map;
      final errors = line['std_errors']! as Map;
      expect(written['v'], [for (final id in ids) values[id]]);
      expect(written['se'], [for (final id in ids) errors[id]]);
    }
  });

  test('a bad line stops the run with its number and no file', () async {
    final s = newGame(1);
    final legal = legalActions(s);
    final good = positionJson(
      s,
      legal,
      teacher: (seed) => TeacherPlayer(seed: seed, deals: 2),
    );
    final input = File('${dir.path}/bad.jsonl');
    for (final (bad, why) in [
      ('nope', 'not JSON'),
      (positionJson(s, legal), 'no Teacher values'),
    ]) {
      input.writeAsStringSync('$good\n\n$bad\n');
      final out = File('${dir.path}/bad-net.jsonl');
      final err = StringBuffer();
      expect(
        await netDataCommand([input.path, out.path], StringBuffer(), err),
        1,
      );
      expect('$err', contains('${input.path} line 3: $why'));
      expect(out.existsSync(), isFalse);
    }
  });

  test('wrong arguments print the usage and exit with 64', () async {
    for (final args in [
      <String>[],
      ['in.jsonl'],
      ['in.jsonl', 'out.jsonl', 'more'],
    ]) {
      final err = StringBuffer();
      expect(await netDataCommand(args, StringBuffer(), err), 64);
      expect('$err', contains('usage: dart run bin/net_data.dart'));
    }
  });
}
