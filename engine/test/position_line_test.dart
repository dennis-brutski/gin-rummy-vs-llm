import 'dart:convert';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

/// Positions whose player has a choice, by name: one of each kind a line must carry.
Future<List<(String, GameState)>> _positions() async {
  final states = <GameState>[];
  await playGame(
    [GreedyPlayer(), CarefulPlayer()],
    4,
    onDecision: (before, _, legal, _) {
      if (legal.length >= 2) states.add(before);
    },
  );
  return [
    ('first', states.first),
    ('card taken', states.firstWhere((s) => s.takenThisTurn != null)),
    (
      'later hand',
      states.firstWhere(
        (s) =>
            s.handNo > 1 && s.scores.any((n) => n > 0) && s.history.isNotEmpty,
      ),
    ),
  ];
}

/// Everything a line keeps of [s].
Object _parts(GameState s) => [
  s.seed, s.handNo, s.dealer, s.turn, s.phase, s.hands, s.stock, //
  s.discardPile, s.scores, s.handsWon, s.history, s.takenThisTurn,
];

TeacherPlayer _teacher(int seed) => TeacherPlayer(seed: seed, deals: 2);

void main() {
  late String good;
  late String labelled;
  setUpAll(() {
    final s = newGame(1);
    good = positionJson(s, legalActions(s));
    labelled = positionJson(s, legalActions(s), teacher: _teacher);
  });

  /// [line] after [change].
  String changed(
    String line,
    void Function(Map<String, Object?> fields) change,
  ) {
    final fields = jsonDecode(line) as Map<String, Object?>;
    change(fields);
    return jsonEncode(fields);
  }

  Matcher refuses(Object message) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', message),
  );

  test('a state goes to a line and back, with and without labels', () async {
    for (final (name, s) in await _positions()) {
      final legal = legalActions(s);
      for (final teacher in [null, _teacher]) {
        final text = positionJson(s, legal, teacher: teacher);
        final p = readPositionLine(text, path: 'f', number: 1);
        expect(_parts(p.state), _parts(s), reason: name);
        expect(p.legal, legal);
        expect(jsonEncode(p.fields), text);
        final taught = teacher
            ?.call(s.seed)
            .decideNow(viewFor(s, s.turn), legal);
        expect(p.values, taught?.meta['values']);
        expect(p.stdErrors, taught?.meta['std_errors']);
      }
    }
  });

  test('each kind of bad line is refused with its file and number', () {
    void refused(String text, String why, {Labels labels = Labels.none}) =>
        expect(
          () => readPositionLine(
            text,
            path: 'f.jsonl',
            number: 7,
            labels: labels,
          ),
          refuses(startsWith('f.jsonl line 7: $why')),
          reason: why,
        );
    refused('nope', 'not JSON');
    refused('[1]', 'not a JSON object');
    for (final key in (jsonDecode(good) as Map).keys) {
      refused(changed(good, (f) => f.remove(key)), 'missing field "$key"');
    }
    refused(changed(good, (f) => f['stock'] = null), 'field "stock" is null');
    refused(changed(good, (f) => f['seed'] = 'x'), 'not a position (');
    refused(changed(good, (f) => f['turn'] = 5), 'not a position of two seats');
    refused(changed(good, (f) => f['stock'] = ['1♣']), 'Not a card: 1♣');
    refused(
      changed(good, (f) => f['legal'] = ['pass']),
      'legal [pass] differs',
    );
    refused(
      changed(
        good,
        (f) => f['legal'] = (f['legal']! as List).reversed.toList(),
      ),
      'legal [',
    );
  });

  test('labels are needed only where the tool asks for them', () {
    PositionLine read(String text, Labels labels) =>
        readPositionLine(text, path: 'f', number: 1, labels: labels);
    final noErrors = changed(labelled, (f) => f.remove('std_errors'));
    final oneMissing = changed(
      labelled,
      (f) => (f['values']! as Map).remove('pass'),
    );
    final notANumber = changed(
      labelled,
      (f) => (f['std_errors']! as Map)['pass'] = null,
    );

    expect(read(good, Labels.none).values, isNull);
    expect(read(oneMissing, Labels.none).values, isNull);
    expect(read(noErrors, Labels.valuesOnly).values, isNotNull);
    expect(read(labelled, Labels.valuesAndErrors).stdErrors, isNotNull);

    expect(
      () => read(good, Labels.valuesOnly),
      refuses(
        'f line 1: no Teacher values; '
        'write the file with positions.dart --teacher',
      ),
    );
    expect(
      () => read(oneMissing, Labels.valuesOnly),
      refuses('f line 1: no number for "pass" in "values"'),
    );
    expect(
      () => read(noErrors, Labels.valuesAndErrors),
      refuses(startsWith('f line 1: no Teacher std_errors')),
    );
    expect(
      () => read(notANumber, Labels.valuesAndErrors),
      refuses('f line 1: no number for "pass" in "std_errors"'),
    );
  });

  group('readPositionLines', () {
    Stream<PositionLine> read(List<int> bytes) =>
        readPositionLines('f.jsonl', Stream.value(bytes));

    test('skips blank lines but counts them', () async {
      final text = '\n$good\r\n  \n$labelled';
      final read0 = await read(utf8.encode(text)).toList();
      expect([for (final p in read0) p.number], [2, 4]);
      expect([for (final p in read0) jsonEncode(p.fields)], [good, labelled]);
    });

    test('gives the lines before a bad one, then names it', () {
      expect(
        read(utf8.encode('$good\n\nnope\n$good\n')),
        emitsInOrder([
          isA<PositionLine>(),
          emitsError(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              'f.jsonl line 3: not JSON',
            ),
          ),
          emitsDone,
        ]),
      );
    });

    test('names a line that is not UTF-8', () {
      expect(
        read([...utf8.encode('$good\n'), 0x22, 0xff, 0x22, 0x0a]).toList(),
        refuses('f.jsonl line 2: not UTF-8'),
      );
    });
  });
}
