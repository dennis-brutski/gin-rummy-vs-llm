import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/bots/bot_by_name.dart';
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
}
