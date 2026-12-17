import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

import '../bin/src/positions_command.dart';
import '../bin/src/value_lost_command.dart';

const commands = {
  'positions': positionsCommand,
  'value_lost': valueLostCommand,
};

/// What a command wrote and its exit code.
typedef CommandResult = ({int exitCode, String stdout, String stderr});

Future<CommandResult> run(String command, List<String> args) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await commands[command]!(args, out, err);
  return (exitCode: code, stdout: '$out', stderr: '$err');
}

void main() {
  late Directory dir;
  setUpAll(() => dir = Directory.systemTemp.createTempSync('value_lost'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  test('on hand-made values', () {
    final values = {'a': 3, 'b': -1.5};
    expect(valueLost(values, 'a'), 0);
    expect(valueLost(values, 'b'), 4.5);
    expect(() => valueLost(values, 'z'), throwsArgumentError);
  });

  test('kinds', () {
    final c5 = Card.parse('5♣');
    final k9 = Card.parse('9♥');
    expect(
      decisionKindOf(Phase.upcard, [PassUpcard(), TakeUpcard(c5)]),
      DecisionKind.draw,
    );
    expect(
      decisionKindOf(Phase.discard, [Discard(c5), Discard(k9)]),
      DecisionKind.discard,
    );
    expect(
      decisionKindOf(Phase.discard, [Discard(c5), Knock(k9), Discard(k9)]),
      DecisionKind.knockOrGin,
    );
    expect(
      decisionKindOf(Phase.discard, [BigGin(), Discard(c5)]),
      DecisionKind.knockOrGin,
    );
  });

  test('the line', () {
    expect(
      valueLostLine('x', [
        (DecisionKind.draw, 1),
        (DecisionKind.draw, 2),
        (DecisionKind.knockOrGin, 6),
      ]),
      'x: value lost 3.00 over 3 positions | draw 1.50 (2) | '
      'knock or gin 6.00 (1)',
    );
  });

  test('labelled lines', () {
    final lines = labelledPositionsFrom('f.jsonl', [
      '{"legal": ["pass", "take upcard 5♣"], '
          '"values": {"pass": 1, "take upcard 5♣": -0.5}}',
      '  ',
    ]);
    expect(lines, hasLength(1));
    expect(legalOf(lines.single), [PassUpcard(), TakeUpcard(Card.parse('5♣'))]);
    expect(valuesOf(lines.single), {'pass': 1, 'take upcard 5♣': -0.5});
    for (final (texts, message) in [
      (['{"values": {}}', 'nope'], 'f.jsonl line 2: not JSON'),
      (['[1]'], 'f.jsonl line 1: not a JSON object'),
      (['{"legal": []}'], 'f.jsonl line 1: no Teacher values'),
    ]) {
      expect(
        () => labelledPositionsFrom('f.jsonl', texts),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            startsWith(message),
          ),
        ),
      );
    }
  });

  test('the Teacher loses nothing against itself', () async {
    final file = '${dir.path}/teacher.jsonl';
    final made = await run('positions', [
      '--count', '5', '--seed', '9000000', '--teacher', '5', '--out', file, //
    ]);
    expect(made.exitCode, 0, reason: made.stderr);
    final outputs = <String>[];
    for (final jobs in ['1', '3']) {
      final r = await run('value_lost', [
        '--positions', file, '--players', 'teacher:5:0,greedy', //
        '--jobs', jobs,
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      outputs.add(r.stdout);
    }
    final lines = outputs.first.trim().split('\n');
    expect(lines, hasLength(2));
    expect(
      lines[0],
      startsWith('teacher:5:0: value lost 0.00 over 5 positions'),
    );
    expect(lines[1], startsWith('greedy: value lost '));
    expect(outputs[1], outputs[0]);
  });

  test('wrong input', () async {
    final file = '${dir.path}/plain.jsonl';
    final made = await run('positions', [
      '--count', '2', '--seed', '9000000', '--out', file, //
    ]);
    expect(made.exitCode, 0, reason: made.stderr);

    final noValues = await run('value_lost', [
      '--positions', file, '--players', 'greedy', //
    ]);
    expect(noValues.exitCode, 64);
    expect(noValues.stderr, contains('line 1'));

    final noPositions = await run('value_lost', ['--players', 'greedy']);
    expect(noPositions.exitCode, 64);
    expect(noPositions.stderr, contains('usage:'));

    final unknown = await run('value_lost', [
      '--positions', file, '--players', 'greedy,nobody', //
    ]);
    expect(unknown.exitCode, 64);
    expect(unknown.stderr, contains('usage:'));
  });
}
