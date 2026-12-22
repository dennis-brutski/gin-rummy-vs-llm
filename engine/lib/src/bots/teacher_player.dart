import 'dart:math';

import '../actions.dart';
import '../card.dart';
import '../careful_options.dart';
import '../fast_hand.dart';
import '../game.dart';
import '../known_cards.dart';
import '../opponent_reading.dart';
import '../player.dart';
import '../rollout.dart';
import '../view.dart';
import '../win_chances.dart';
import 'careful_player.dart';

/// What a [TeacherPlayer] values a hand by.
enum TeacherGoal {
  /// The points the hand brings.
  points,

  /// The chance to win the game from the score after the hand, in percent.
  winChance,
}

/// Gives every legal action a value: the average of its [goal] over [deals]
/// imagined deals of the unseen cards, each hand played out by Careful's rules.
/// Plays what Careful would (without reading the opponent), unless another
/// action is better by more than [margin] standard errors.
///
/// [options] change Careful's rules, for the base action and in every
/// playout; they show in [name] and as `options` in `Decision.meta`.
///
/// `Decision.meta` has `values` and `std_errors` by action id, `base` and
/// `deals`. The same seed and position always give the same.
final class TeacherPlayer implements Player {
  TeacherPlayer({
    required this.seed,
    this.deals = 160,
    this.margin = 2,
    this.goal = TeacherGoal.points,
    this.options = const CarefulOptions(),
    this.opponentHand,
  }) : _base = CarefulPlayer(readsOpponent: false, options: options) {
    if (deals < 2) {
      throw ArgumentError.value(deals, 'deals', 'a standard error needs 2');
    }
  }

  final int seed;
  final int deals;
  final double margin;
  final TeacherGoal goal;
  final CarefulOptions options;

  /// The opponent's real cards, for measuring what seeing them is worth:
  /// every deal plays against them instead of an imagined hand; the stock is
  /// still shuffled. An [ArgumentError] if one of them is in the player's hand.
  final List<Card>? opponentHand;

  final CarefulPlayer _base;

  @override
  String get name =>
      switch (goal) {
        TeacherGoal.points => 'teacher',
        TeacherGoal.winChance => 'teacher-win',
      } +
      options.suffix;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      decideNow(view, legal);

  /// [decide], without waiting.
  Decision decideNow(PlayerView view, List<Action> legal) {
    if (legal.length == 1) return Decision(legal.single);

    final base = _base.decideNow(view, legal).action;
    final results = _resultsPerDeal(view, legal);
    final baseResults = results[legal.indexOf(base)];
    // How many of the whole numbers in the results make 1 in the values.
    final unit = switch (goal) {
      TeacherGoal.points => 1,
      TeacherGoal.winChance => WinChances.certain ~/ 100,
    };
    final values = <String, double>{};
    final errors = <String, double>{};
    for (final (i, action) in legal.indexed) {
      values[action.id] = _sum(results[i]) / deals / unit;
      errors[action.id] = _errorOfDifference(results[i], baseResults) / unit;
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
        if (!options.isDefault) 'options': options.label,
      },
    );
  }

  /// For each action of [legal], its result ([_resultOf]) on each of the same
  /// deals.
  List<List<int>> _resultsPerDeal(PlayerView view, List<Action> legal) {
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
    final real = opponentHand == null ? null : cardsToBits(opponentHand!);
    if (real != null && real & hand != 0) {
      throw ArgumentError.value(
        opponentHand,
        'opponentHand',
        'shares a card with the hand',
      );
    }

    final results = [for (final _ in legal) <int>[]];
    for (var deal = 0; deal < deals; deal++) {
      final opponent =
          real ??
          imagineHand(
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
        scores: view.scores,
        options: options,
      );
      for (final (i, action) in legal.indexed) {
        final points = (start.copy()..play(action)).playOut(view.seat);
        results[i].add(_resultOf(points, view));
      }
    }
    return results;
  }

  /// What a hand that brings the player of [view] these [points] counts as, in
  /// whole numbers: the points, or the steps of [WinChances] after it.
  int _resultOf(int points, PlayerView view) {
    if (goal == TeacherGoal.points) return points;
    // Seat 1 deals hand 1, and the deal alternates.
    final nextDealer = view.handNo.isOdd ? 0 : 1;
    return WinChances.careful.steps(
      mine: view.scores[view.seat] + max(points, 0),
      theirs: view.scores[1 - view.seat] + max(-points, 0),
      dealing: view.seat == nextDealer,
    );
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

  /// The standard error of the average of [results] minus [baseResults].
  static double _errorOfDifference(List<int> results, List<int> baseResults) {
    final n = results.length;
    var sum = 0;
    var squares = 0;
    for (var i = 0; i < n; i++) {
      final difference = results[i] - baseResults[i];
      sum += difference;
      squares += difference * difference;
    }
    // Whole numbers up to here, so equal differences give exactly 0.
    return sqrt((n * squares - sum * sum) / (n - 1)) / n;
  }

  static int _sum(List<int> results) => results.fold(0, (a, b) => a + b);

  static int _bit(Card card) => cardsToBits([card]);
}
