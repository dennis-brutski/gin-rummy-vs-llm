import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

GameRecord _record({required int? winner}) => GameRecord(
  seed: 1,
  players: ['model', 'greedy'],
  winner: winner,
  finalScores: [0, 0],
  hands: 1,
  handResults: const [],
);

void main() {
  const own = DecisionOutcome();
  const fallback = DecisionOutcome(fallback: true);

  test('a win by the model\'s own moves counts', () {
    expect(countsAsWin(_record(winner: 0), 0, [own, own]), isTrue);
  });

  test('a win with a fallback move does not count', () {
    expect(countsAsWin(_record(winner: 0), 0, [own, fallback]), isFalse);
  });

  test('a loss and a game without a winner do not count', () {
    expect(countsAsWin(_record(winner: 1), 0, [own]), isFalse);
    expect(countsAsWin(_record(winner: null), 0, [own]), isFalse);
  });
}
