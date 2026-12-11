import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

const _legal = ['take discard 9♠', 'draw stock'];

Parsed _parse(
  String raw, {
  AnswerMode mode = AnswerMode.jsonAction,
  List<String> legal = _legal,
}) => parseReply(LlmReply(raw: raw), mode, legal);

void _expectAction(Parsed p, String id, String? reason) {
  expect(p, isA<ParsedAction>());
  final a = p as ParsedAction;
  expect(a.id, id);
  expect(a.reason, reason);
}

void main() {
  test('plain json', () {
    _expectAction(_parse('{"action": "draw stock"}'), 'draw stock', null);
  });

  test('reason and action', () {
    _expectAction(
      _parse(
        '{"reason": "Keeps the run.", "action": "take discard 9♠"}',
        mode: AnswerMode.jsonReason,
      ),
      'take discard 9♠',
      'Keeps the run.',
    );
  });

  test('finds the JSON object inside other text', () {
    _expectAction(
      _parse('Sure!\n```json\n{"action": "draw stock"}\n```'),
      'draw stock',
      null,
    );
  });

  test('matches legal ids loosely but never guesses', () {
    _expectAction(_parse('{"action": "Draw Stock "}'), 'draw stock', null);
    expect(_parse('{"action": "draw"}'), isA<ParseError>());
    final wrong = _parse('{"action": "discard Q♠"}', legal: ['discard K♠']);
    expect(wrong, isA<ParseError>());
    expect((wrong as ParseError).message, contains('discard Q♠'));
  });

  test('score mode uses reply.action', () {
    final ok = parseReply(
      LlmReply(raw: 'B', action: 'pass'),
      AnswerMode.score,
      ['take upcard 5♦', 'pass'],
    );
    _expectAction(ok, 'pass', null);
    final bad = parseReply(
      LlmReply(raw: 'A', action: 'draw stock'),
      AnswerMode.score,
      ['take upcard 5♦', 'pass'],
    );
    expect(bad, isA<ParseError>());
  });

  test('malformed json', () {
    for (final raw in ['{"action": "draw stock"', 'draw stock', '{action}']) {
      final p = _parse(raw);
      expect(p, isA<ParseError>(), reason: raw);
      expect(
        (p as ParseError).message,
        contains('not valid JSON'),
        reason: raw,
      );
    }
  });

  test('json without a string action is an error', () {
    expect(_parse('{"move": "draw stock"}'), isA<ParseError>());
    expect(_parse('{"action": 3}'), isA<ParseError>());
    expect(_parse('[1, 2]'), isA<ParseError>());
  });
}
