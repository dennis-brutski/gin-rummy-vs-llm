import 'dart:io';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/careful_hand_outcomes.dart';
import 'package:gin_engine/src/hand_outcomes.dart';
import 'package:test/test.dart';

import '../bin/src/hand_outcomes_command.dart';

/// The points of the first hand of `newGame(seed)` from the dealer's side, as
/// two Carefuls play it through the real engine.
Future<int> playedWithEngine(int seed) async {
  final careful = CarefulPlayer(readsOpponent: false);
  var s = newGame(seed);
  final dealer = s.dealer;
  while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
    final d = await careful.decide(viewFor(s, s.turn), legalActions(s));
    s = apply(s, d.action);
  }
  final hand = s.lastHand!;
  if (hand.winner == null) return 0;
  return hand.winner == dealer ? hand.points : -hand.points;
}

int total(Map<int, int> counts) => counts.values.fold(0, (a, b) => a + b);

void main() {
  test('one hand counts as two Carefuls play it through the engine', () async {
    final results = <int>[];
    for (var seed = 1; seed <= 40; seed++) {
      final points = await playedWithEngine(seed);
      results.add(points);
      expect(countHandOutcomes(hands: 1, seed: seed), {
        points: 1,
      }, reason: 'seed $seed');
    }
    // Hands won by either side.
    expect(results, contains(isPositive));
    expect(results, contains(isNegative));
  });

  test('counts the hands of consecutive seeds, lowest points first', () {
    final counts = countHandOutcomes(hands: 300, seed: 7);
    final singles = <int, int>{};
    for (var seed = 7; seed < 307; seed++) {
      final points = countHandOutcomes(hands: 1, seed: seed).keys.single;
      singles[points] = (singles[points] ?? 0) + 1;
    }
    expect(counts, singles);
    expect(total(counts), 300);
    expect(counts.keys, orderedEquals(counts.keys.toList()..sort()));
    expect(countHandOutcomes(hands: 300, seed: 7), counts);
  });

  test('the checked-in counts are of 200,000 hands', () {
    expect(total(carefulHandOutcomes), 200000);
  });

  group('the command', () {
    test('writes the counts as Dart source that names the command', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      const args = ['--hands', '50', '--seed', '3'];
      expect(await handOutcomesCommand(args, out, err), 0, reason: '$err');
      expect('$err', '');
      expect('$out', contains('bin/hand_outcomes.dart --hands 50 --seed 3'));
      expect('$out', contains('const Map<int, int> carefulHandOutcomes = {'));
      final entries = {
        for (final m in RegExp(
          r'^  (-?\d+): (\d+),$',
          multiLine: true,
        ).allMatches('$out'))
          int.parse(m[1]!): int.parse(m[2]!),
      };
      expect(entries, countHandOutcomes(hands: 50, seed: 3));
    });

    test('would write the header of the checked-in file', () async {
      final out = StringBuffer();
      const args = ['--hands', '1', '--seed', '1000000'];
      await handOutcomesCommand(args, out, StringBuffer());
      final header = '$out'
          .split('const ')
          .first
          .replaceFirst('--hands 1 ', '--hands 200000 ');
      final file = File('lib/src/careful_hand_outcomes.dart');
      expect(await file.readAsString(), startsWith(header));
    });

    test('wrong arguments print the usage and exit with 64', () async {
      for (final args in [
        <String>[],
        ['--hands', '10'],
        ['--seed', '1'],
        ['--hands', '0', '--seed', '1'],
        ['--hands', '10', '--seed', 'x'],
        ['--hands', '10', '--seed', '1', '--nope', '1'],
      ]) {
        final err = StringBuffer();
        final out = StringBuffer();
        expect(await handOutcomesCommand(args, out, err), 64, reason: '$args');
        expect('$err', contains('usage: dart run bin/hand_outcomes.dart'));
        expect('$out', '');
      }
    });
  });
}
