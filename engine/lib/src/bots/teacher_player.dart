import 'dart:math';

import '../actions.dart';
import '../card.dart';
import '../fast_hand.dart';
import '../game.dart';
import '../known_cards.dart';
import '../opponent_reading.dart';
import '../player.dart';
import '../rollout.dart';
import '../view.dart';
import 'careful_player.dart';

/// Gives every legal action a value: the average points over [deals] imagined
/// deals of the unseen cards, each hand played out by Careful's rules. Plays
/// what Careful would (without reading the opponent), unless another action is
/// better by more than [margin] standard errors.
///
/// `Decision.meta` has `values` and `std_errors` by action id, `base` and
/// `deals`. The same seed and position always give the same.
final class TeacherPlayer implements Player {
  TeacherPlayer({required this.seed, this.deals = 160, this.margin = 2}) {
    if (deals < 2) {
      throw ArgumentError.value(deals, 'deals', 'a standard error needs 2');
    }
  }

  final int seed;
  final int deals;
  final double margin;

  final _base = CarefulPlayer(readsOpponent: false);

  @override
  String get name => 'teacher';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      decideNow(view, legal);

  /// [decide], without waiting.
  Decision decideNow(PlayerView view, List<Action> legal) {
    if (legal.length == 1) return Decision(legal.single);

    final base = _base.decideNow(view, legal).action;
    final points = _pointsPerDeal(view, legal);
    final basePoints = points[legal.indexOf(base)];
    final values = <String, double>{};
    final errors = <String, double>{};
    for (final (i, action) in legal.indexed) {
      values[action.id] = _sum(points[i]) / deals;
      errors[action.id] = _errorOfDifference(points[i], basePoints);
    }

    var best = base;
    for (final action in legal) {
      final value = values[action.id]!;
      final lead = value - values[base.id]!;
      if (lead > margin * errors[action.id]! && value > values[best.id]!) {
        best = action;
      }
    }
    return Decision(
      best,
      meta: {
        'values': values,
        'std_errors': errors,
        'base': base.id,
        'deals': deals,
      },
    );
  }

  /// For each action of [legal], its points on each of the same deals.
  List<List<int>> _pointsPerDeal(PlayerView view, List<Action> legal) {
    final random = Random(
      seed * 100003 + view.handNo * 1009 + view.history.length,
    );
    final hand = cardsToBits(view.hand);
    final pile = cardsToBits(view.discardPile);
    final known = cardsToBits(knownOpponentCards(view));
    final unseen = cardsToBits(fullDeck()) & ~(hand | pile | known);
    _checkCount(view, unseen: unseen, known: known);
    final turns = opponentTurns(view);
    final thrown = view.history.where((m) => m.action is Discard).length;

    final points = [for (final _ in legal) <int>[]];
    for (var deal = 0; deal < deals; deal++) {
      final opponent = imagineHand(
        known: known,
        unseen: unseen,
        turns: turns,
        random: random,
      );
      final start = HandInPlay(
        turn: view.seat,
        point: _pointOf(view, legal),
        hands: view.seat == 0 ? [hand, opponent] : [opponent, hand],
        stock: [for (final card in bitsToCards(unseen & ~opponent)) _bit(card)]
          ..shuffle(random),
        pile: pile,
        top: view.discardPile.isEmpty ? 0 : _bit(view.discardPile.last),
        thrown: thrown,
        taken: view.takenThisTurn == null ? 0 : _bit(view.takenThisTurn!),
      );
      for (final (i, action) in legal.indexed) {
        points[i].add((start.copy()..play(action)).playOut(view.seat));
      }
    }
    return points;
  }

  static void _checkCount(
    PlayerView view, {
    required int unseen,
    required int known,
  }) {
    final count = bitsToCards(unseen).length;
    final expected = 10 - bitsToCards(known).length + view.stockCount;
    if (count != expected) {
      throw StateError('$count unseen cards in the view, not $expected');
    }
  }

  static TurnPoint _pointOf(PlayerView view, List<Action> legal) =>
      switch (view.phase) {
        Phase.upcard =>
          view.history.isEmpty ? TurnPoint.upcard : TurnPoint.dealerUpcard,
        Phase.draw =>
          legal.any((a) => a is TakeDiscard)
              ? TurnPoint.draw
              : TurnPoint.stockDraw,
        _ => TurnPoint.discard,
      };

  /// The standard error of the average of [points] minus [basePoints].
  static double _errorOfDifference(List<int> points, List<int> basePoints) {
    final n = points.length;
    var sum = 0;
    var squares = 0;
    for (var i = 0; i < n; i++) {
      final difference = points[i] - basePoints[i];
      sum += difference;
      squares += difference * difference;
    }
    // Whole numbers up to here, so equal differences give exactly 0.
    return sqrt((n * squares - sum * sum) / (n - 1)) / n;
  }

  static int _sum(List<int> points) => points.fold(0, (a, b) => a + b);

  static int _bit(Card card) => cardsToBits([card]);
}
