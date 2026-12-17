import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

void main() {
  test('makes each bot from its name', () {
    expect(botByName('greedy', 1), isA<GreedyPlayer>());
    expect(botByName('random', 1), isA<RandomPlayer>());
    expect(botByName('careful', 1), isA<CarefulPlayer>());
    expect(botByName('patient', 1), isA<PatientPlayer>());
  });

  test('every listed name makes a bot of that name', () {
    expect(botNames, hasLength(4));
    for (final name in botNames) {
      expect(botByName(name, 1).name, name);
    }
  });

  test('gives the seed to the random bot', () async {
    final view = viewFor(newGame(1), 0);
    final legal = [for (final c in fullDeck()) Discard(c)];
    Future<Action> first(int seed) async =>
        (await botByName('random', seed).decide(view, legal)).action;
    for (final seed in [1, 2, 3]) {
      expect(
        await first(seed),
        (await RandomPlayer(seed).decide(view, legal)).action,
      );
    }
  });

  test('an unknown name throws an error that lists the valid ones', () {
    expect(
      () => botByName('gredy', 1),
      throwsA(
        isA<ArgumentError>().having(
          (e) => '$e',
          'text',
          allOf(
            contains('gredy'),
            contains('greedy'),
            contains('random'),
            contains('careful'),
            contains('patient'),
          ),
        ),
      ),
    );
  });

  group('teacher', () {
    test('with its defaults, or given deals and margin', () {
      for (final (name, deals, margin) in [
        ('teacher', 160, 2.0),
        ('teacher:40', 40, 2.0),
        ('teacher:40:1.5', 40, 1.5),
      ]) {
        expect(isBotName(name), isTrue, reason: name);
        expect(
          botByName(name, 7),
          isA<TeacherPlayer>()
              .having((t) => t.seed, 'seed', 7)
              .having((t) => t.deals, 'deals', deals)
              .having((t) => t.margin, 'margin', margin),
        );
      }
    });

    test('with bad settings is no bot', () {
      for (final name in [
        'teacher:', 'teacher:x', 'teacher:1', 'teacher:-5', 'teacher:40:', //
        'teacher:40:x', 'teacher:40:-1', 'teacher:40:NaN', 'teacher:40:2:1',
        'teachers', 'greedy:40',
      ]) {
        expect(isBotName(name), isFalse, reason: name);
        expect(() => botByName(name, 1), throwsArgumentError, reason: name);
      }
    });

    test('that values the chance to win, with the same settings', () {
      for (final (name, deals, margin) in [
        ('teacher-win', 160, 2.0),
        ('teacher-win:40', 40, 2.0),
        ('teacher-win:40:1.5', 40, 1.5),
      ]) {
        expect(isBotName(name), isTrue, reason: name);
        expect(
          botByName(name, 7),
          isA<TeacherPlayer>()
              .having((t) => t.name, 'name', 'teacher-win')
              .having((t) => t.seed, 'seed', 7)
              .having((t) => t.deals, 'deals', deals)
              .having((t) => t.margin, 'margin', margin),
        );
      }
      expect(botByName('teacher:40', 7).name, 'teacher');
      expect(botNamesHelp, contains('teacher-win[:deals[:margin]]'));
    });

    test('that values the chance to win, with bad settings is no bot', () {
      for (final name in [
        'teacher-win:', 'teacher-win:x', 'teacher-win:1', //
        'teacher-win:40:', 'teacher-win:40:-1', 'teacher-win:40:NaN',
        'teacher-win:40:2:1', 'teacher-wins', 'teacher-',
      ]) {
        expect(isBotName(name), isFalse, reason: name);
        expect(() => botByName(name, 1), throwsArgumentError, reason: name);
      }
    });
  });
}
