import 'dart:math';

import '../actions.dart';
import '../player.dart';
import '../view.dart';

/// A uniformly random legal action, except that it always ends the hand when
/// it can: big gin, else a random gin, else a random knock.
final class RandomPlayer implements Player {
  RandomPlayer(int seed) : _random = Random(seed);

  final Random _random;

  @override
  String get name => 'random';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final bigGins = legal.whereType<BigGin>().toList();
    final gins = legal.whereType<Gin>().toList();
    final knocks = legal.whereType<Knock>().toList();
    final pool = bigGins.isNotEmpty
        ? bigGins
        : gins.isNotEmpty
        ? gins
        : knocks.isNotEmpty
        ? knocks
        : legal;
    return Decision(pool[_random.nextInt(pool.length)]);
  }
}
