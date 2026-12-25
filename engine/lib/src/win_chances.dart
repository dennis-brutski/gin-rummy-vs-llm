import 'careful_hand_outcomes.dart';
import 'neural_hand_outcomes.dart';

/// The chance to win the game from every score and for either dealer, worked
/// out from how often each result of a hand comes up.
///
/// In whole steps of 0.001 percent, so that sums and differences are exact.
final class WinChances {
  /// [outcomes] counts hands by points: positive if the dealer wins, negative
  /// if the other seat does, 0 for a drawn hand.
  WinChances(Map<int, int> outcomes) : _dealer = _solve(outcomes);

  /// With both players playing as Careful; worked out when first used.
  static final WinChances careful = WinChances(carefulHandOutcomes);

  /// With both players playing as a strong network; worked out when first used.
  static final WinChances neural = WinChances(neuralHandOutcomes);

  /// The steps of a game already won.
  static const certain = 100000;

  /// The score that wins the game.
  static const _goal = 100;

  /// The steps of the player who deals the next hand, at [_index] of its score
  /// and the other player's.
  final List<int> _dealer;

  /// The chance of a player with [mine] points against one with [theirs];
  /// [dealing] if it deals the next hand.
  int steps({required int mine, required int theirs, required bool dealing}) {
    if (mine >= _goal) return certain;
    if (theirs >= _goal) return 0;
    return dealing
        ? _dealer[_index(mine, theirs)]
        : certain - _dealer[_index(theirs, mine)];
  }

  static int _index(int dealer, int other) => dealer * _goal + other;

  static List<int> _solve(Map<int, int> outcomes) {
    final hands = outcomes.values.fold(0, (a, b) => a + b);
    final drawn = outcomes[0] ?? 0;
    if (hands == drawn) {
      throw ArgumentError.value(outcomes, 'outcomes', 'no hand was won');
    }
    final draw = drawn / hands;
    final won = [
      for (final MapEntry(key: points, value: count) in outcomes.entries)
        if (points != 0) (points: points, share: count / hands),
    ];

    final chances = List.filled(_goal * _goal, 0.0);

    /// The dealer's chance at a score, but for the hands that are drawn.
    double unlessDrawn(int dealer, int other) {
      var chance = 0.0;
      for (final (:points, :share) in won) {
        if (points > 0) {
          final score = dealer + points;
          // After the hand the other player deals.
          chance +=
              share * (score >= _goal ? 1 : 1 - chances[_index(other, score)]);
        } else {
          final score = other - points;
          if (score < _goal) {
            chance += share * (1 - chances[_index(score, dealer)]);
          }
        }
      }
      return chance;
    }

    // A won hand raises the sum of the scores, so those after it are known.
    for (var sum = 2 * (_goal - 1); sum >= 0; sum--) {
      for (var high = (sum + 1) ~/ 2; high < _goal && high <= sum; high++) {
        final low = sum - high;
        // A drawn hand leaves the score and makes the other player the dealer:
        //   x = a + draw * (1 - y), y = b + draw * (1 - x)
        // for the chances x and y of the two players when they deal.
        final a = unlessDrawn(high, low);
        final b = unlessDrawn(low, high);
        final whole = 1 - draw * draw;
        chances[_index(high, low)] = (a + draw * (1 - b - draw)) / whole;
        chances[_index(low, high)] = (b + draw * (1 - a - draw)) / whole;
      }
    }
    return [for (final chance in chances) (chance * certain).round()];
  }
}
