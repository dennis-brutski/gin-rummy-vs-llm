import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/models/move_chances.dart';
import 'package:gin_engine/gin_engine.dart';

Card _c(String text) => Card.parse(text);

void main() {
  group('chanceText', () {
    for (final (chance, text) in [
      (0.0, '<1%'),
      (0.00499, '<1%'),
      (0.005, '1%'),
      (0.014, '1%'),
      (0.62, '62%'),
      (0.99, '99%'),
      (0.99499, '99%'),
      (0.995, '>99%'),
      (1.0, '>99%'),
    ]) {
      test('$chance reads $text', () => expect(chanceText(chance), text));
    }
  });

  test('the draw: the stock and the pile carry their chances; the move is '
      'marked', () {
    final take = TakeDiscard(_c('7♥'));
    final v = MoveChances({const DrawStock(): 0.25, take: 0.75}, take);
    expect(v.stock!.text, '25%');
    expect(v.stock!.best, isFalse);
    expect(v.pile!.text, '75%');
    expect(v.pile!.best, isTrue);
    expect(v.card(_c('7♥')), isNull);
  });

  test('the upcard: pass on the stock, the upcard on the pile', () {
    final v = MoveChances({
      TakeUpcard(_c('2♣')): 0.4,
      const PassUpcard(): 0.6,
    }, const PassUpcard());
    expect(v.stock!.text, '60%');
    expect(v.stock!.best, isTrue);
    expect(v.pile!.text, '40%');
    expect(v.pile!.best, isFalse);
  });

  group('the discard phase', () {
    MoveChances chances(Action move) => MoveChances({
      Discard(_c('K♦')): 0.02,
      Discard(_c('4♥')): 0.31,
      Knock(_c('K♦')): 0.33,
      Gin(_c('4♥')): 0.34,
    }, move);

    test('each card carries the chance of only discarding it; no pile chips',
        () {
      final v = chances(Discard(_c('4♥')));
      expect(v.card(_c('K♦'))!.text, '2%');
      expect(v.card(_c('K♦'))!.best, isFalse);
      expect(v.card(_c('4♥'))!.text, '31%');
      expect(v.card(_c('4♥'))!.best, isTrue);
      expect(v.card(_c('A♠')), isNull);
      expect(v.stock, isNull);
      expect(v.pile, isNull);
    });

    test('the Knock and Gin buttons carry their chances', () {
      final v = chances(Discard(_c('4♥')));
      expect(v.button(Knock(_c('K♦')))!.text, '33%');
      expect(v.button(Knock(_c('K♦')))!.best, isFalse);
      expect(v.button(Gin(_c('4♥')))!.text, '34%');
      expect(v.button(Knock(_c('4♥'))), isNull);
      expect(v.button(Discard(_c('K♦'))), isNull);
    });

    test("a knock as the network's move marks its card and the button", () {
      final v = chances(Knock(_c('K♦')));
      expect(v.button(Knock(_c('K♦')))!.best, isTrue);
      expect(v.card(_c('K♦'))!.best, isTrue);
      expect(v.card(_c('K♦'))!.text, '2%');
      expect(v.card(_c('4♥'))!.best, isFalse);
    });

    test("a gin as the network's move marks its card", () {
      final v = chances(Gin(_c('4♥')));
      expect(v.button(Gin(_c('4♥')))!.best, isTrue);
      expect(v.card(_c('4♥'))!.best, isTrue);
    });
  });

  test('big gin shows on its button', () {
    final v = MoveChances({const BigGin(): 1, Discard(_c('K♦')): 0}, const BigGin());
    expect(v.button(const BigGin())!.text, '>99%');
    expect(v.button(const BigGin())!.best, isTrue);
  });

  group('chances to win', () {
    MoveChances chances(Action move) => MoveChances({
      Knock(_c('K♦')): 0.7,
      Discard(_c('4♥')): 0.55,
    }, move, toWin: true);

    test('only the compared moves show one', () {
      final v = chances(Discard(_c('4♥')));
      expect(v.card(_c('4♥'))!.text, '55%');
      expect(v.card(_c('4♥'))!.best, isTrue);
      expect(v.card(_c('K♦')), isNull);
      expect(v.card(_c('9♠')), isNull);
      expect(v.button(Knock(_c('K♦')))!.text, '70%');
    });

    test('a knock as the move marks its card, with its own chance', () {
      final v = chances(Knock(_c('K♦')));
      expect(v.card(_c('K♦'))!.text, '70%');
      expect(v.card(_c('K♦'))!.best, isTrue);
      expect(v.card(_c('4♥'))!.best, isFalse);
    });

    test('semantics say what they are', () {
      final v = chances(Knock(_c('K♦')));
      expect(
        v.card(_c('K♦'))!.semantics,
        "70% to win, Thinking Neural bot's move",
      );
      expect(v.card(_c('4♥'))!.semantics, '55% to win');
    });
  });

  test("semantics say the chance, and the Neural bot's move", () {
    final v = MoveChances({
      const DrawStock(): 0.62,
      TakeDiscard(_c('7♥')): 0.38,
    }, const DrawStock());
    expect(v.stock!.semantics, "Neural bot 62%, Neural bot's move");
    expect(v.pile!.semantics, 'Neural bot 38%');
  });
}
