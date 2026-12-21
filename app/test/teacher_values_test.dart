import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/teacher_values.dart';
import 'package:gin_engine/gin_engine.dart';

Card _c(String text) => Card.parse(text);

/// A decision for [best] with [values] by action id, as the Teacher gives.
Decision _decision(Action best, Map<String, double> values) =>
    Decision(best, meta: {'values': values});

void main() {
  group('teacherValueText', () {
    for (final (value, text) in [
      (4.2, '+4.2'),
      (4.25, '+4.3'),
      (-1.8, '−1.8'),
      (0.0, '0.0'),
      (0.04, '0.0'),
      (-0.04, '0.0'),
      (12.0, '+12.0'),
    ]) {
      test('$value reads $text', () => expect(teacherValueText(value), text));
    }
  });

  group('the draw phase', () {
    const legal = <Action>[DrawStock(), TakeDiscard(Card(7, Suit.hearts))];
    final take = legal[1];

    test('the stock and the pile carry their values; the move is marked', () {
      final v = TeacherValues(
        legal,
        _decision(take, {'draw stock': -1.5, take.id: 3.25}),
      );
      expect(v.ready, isTrue);
      expect(v.stock!.text, '−1.5');
      expect(v.stock!.best, isFalse);
      expect(v.pile!.text, '+3.3');
      expect(v.pile!.best, isTrue);
      expect(v.card(_c('7♥')), isNull);
    });

    test('before the result, both show "…"', () {
      final v = TeacherValues(legal);
      expect(v.ready, isFalse);
      expect(v.stock!.text, '…');
      expect(v.pile!.text, '…');
      expect(v.stock!.best || v.pile!.best, isFalse);
    });
  });

  test('the upcard: pass on the stock, the upcard on the pile', () {
    const legal = <Action>[TakeUpcard(Card(2, Suit.clubs)), PassUpcard()];
    final v = TeacherValues(
      legal,
      _decision(const PassUpcard(), {legal[0].id: 0.5, 'pass': 1}),
    );
    expect(v.stock!.text, '+1.0');
    expect(v.stock!.best, isTrue);
    expect(v.pile!.text, '+0.5');
  });

  group('the discard phase', () {
    final legal = <Action>[
      Discard(_c('K♦')),
      Discard(_c('4♥')),
      Knock(_c('K♦')),
      Gin(_c('4♥')),
    ];
    Map<String, double> values() => {
      'discard K♦': -2,
      'discard 4♥': 1,
      'knock, discarding K♦': 6.1,
      'gin, discarding 4♥': 9,
    };

    test('each card carries the value of discarding it; no pile chips', () {
      final v = TeacherValues(legal, _decision(legal[1], values()));
      expect(v.card(_c('K♦'))!.text, '−2.0');
      expect(v.card(_c('K♦'))!.best, isFalse);
      expect(v.card(_c('4♥'))!.text, '+1.0');
      expect(v.card(_c('4♥'))!.best, isTrue);
      expect(v.card(_c('A♠')), isNull);
      expect(v.stock, isNull);
      expect(v.pile, isNull);
    });

    test('the Knock and Gin buttons carry their values', () {
      final v = TeacherValues(legal, _decision(legal[1], values()));
      expect(v.button(Knock(_c('K♦')))!.text, '+6.1');
      expect(v.button(Knock(_c('K♦')))!.best, isFalse);
      expect(v.button(Gin(_c('4♥')))!.text, '+9.0');
      expect(v.button(Knock(_c('4♥'))), isNull);
      expect(v.button(Discard(_c('K♦'))), isNull);
    });

    test("a knock as the Teacher's move marks its card and the button", () {
      final v = TeacherValues(legal, _decision(legal[2], values()));
      expect(v.button(Knock(_c('K♦')))!.best, isTrue);
      expect(v.card(_c('K♦'))!.best, isTrue);
      expect(v.card(_c('K♦'))!.text, '−2.0');
      expect(v.card(_c('4♥'))!.best, isFalse);
    });

    test("a gin as the Teacher's move marks its card", () {
      final v = TeacherValues(legal, _decision(legal[3], values()));
      expect(v.button(Gin(_c('4♥')))!.best, isTrue);
      expect(v.card(_c('4♥'))!.best, isTrue);
    });
  });

  test('big gin shows on its button', () {
    const legal = <Action>[BigGin(), DrawStock()];
    final v = TeacherValues(
      legal,
      _decision(const BigGin(), {'big gin': 31, 'draw stock': 2}),
    );
    expect(v.button(const BigGin())!.text, '+31.0');
    expect(v.button(const BigGin())!.best, isTrue);
  });

  group('semantics', () {
    test("say the value, and the Teacher's move", () {
      const legal = <Action>[DrawStock(), TakeDiscard(Card(7, Suit.hearts))];
      final v = TeacherValues(
        legal,
        _decision(legal[1], {'draw stock': 4.2, legal[1].id: 5}),
      );
      expect(v.stock!.semantics, 'Teacher +4.2');
      expect(v.pile!.semantics, "Teacher +5.0, Teacher's move");
    });
  });
}
