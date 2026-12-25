import 'dart:math';

import 'package:test/test.dart';

import '../bin/src/luck_sums.dart';

void main() {
  test('takes the luck out and leaves the share of games won', () {
    final random = Random(1);
    double noise() => random.nextDouble() - 0.5;
    final luck = [for (var i = 0; i < 4000; i++) noise()];
    final won = [for (final l in luck) 0.55 + 0.8 * l + 0.2 * noise()];
    final (:fair, :share) = withoutLuck(won, luck);
    expect(share, closeTo(0.8, 0.02));
    expect(fair.mean, closeTo(0.55, 3 * fair.error));
    expect(fair.error, lessThan(estimate(won).error / 3));
  });

  test('without any luck measured nothing changes', () {
    final (:fair, :share) = withoutLuck([1, 0, 1, 1], [0, 0, 0, 0]);
    expect((fair.mean, share), (0.75, 0));
  });

  test('pairs the two games of a deal and drops a lone one', () {
    GameLuck game(int n, int seed) => (game: n, seed: seed, won: true, deal: 0.0, own: 0.0, theirs: 0.0);
    final p = pairs([game(3, 8), game(1, 7), game(5, 9), game(2, 7), game(4, 8)]);
    expect(p.keys, [7, 8]);
  });
}
