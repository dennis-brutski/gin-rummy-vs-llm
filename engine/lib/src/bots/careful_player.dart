import 'dart:math';

import '../actions.dart';
import '../careful_options.dart';
import '../careful_rules.dart';
import '../fast_hand.dart';
import '../player.dart';
import '../seat_knowledge.dart';
import '../view.dart';

/// A stronger opponent than Greedy: takes a face-up card only if it joins a
/// meld and lowers the deadwood, weighs a knock against the chance of gin,
/// keeps cards that can still meld and, if [readsOpponent], avoids throwing
/// what the opponent seems to collect. Deterministic. [options] change its
/// rules; they show in [name] and in each decision's `meta` as `options`.
///
/// For measuring only, never a source of training labels.
final class CarefulPlayer implements Player {
  CarefulPlayer({
    this.readsOpponent = true,
    this.options = const CarefulOptions(),
  });

  final bool readsOpponent;
  final CarefulOptions options;

  @override
  String get name => 'careful${options.suffix}';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async =>
      decideNow(view, legal);

  /// [decide], without waiting.
  Decision decideNow(PlayerView view, List<Action> legal) {
    final action = actionFor(SeatKnowledge.of(view), legal);
    return options.isDefault
        ? Decision(action)
        : Decision(action, meta: {'options': options.label});
  }

  /// The move of [decideNow] for a player who knows [seen].
  Action actionFor(SeatKnowledge seen, List<Action> legal) {
    if (!legal.any((a) => a is Discard)) return _drawAction(seen, legal);

    final choice = carefulThrow(
      hand: seen.hand,
      pile: seen.pile,
      thrown: seen.thrown,
      taken: seen.taken,
      opponentHas: readsOpponent ? seen.opponentHolds : 0,
      opponentThrew: readsOpponent ? seen.opponentThrew : 0,
      options: options,
      highestScore: seen.view.scores.reduce(max),
    );
    if (choice.move == CarefulMove.bigGin) return const BigGin();
    final card = bitsToCards(choice.card).single;
    return switch (choice.move) {
      CarefulMove.gin => Gin(card),
      CarefulMove.knock => Knock(card),
      _ => Discard(card),
    };
  }

  static Action _drawAction(SeatKnowledge seen, List<Action> legal) {
    for (final a in legal) {
      if (a case TakeUpcard(:final card) || TakeDiscard(:final card)
          when carefulTakes(seen.hand, cardsToBits([card]))) {
        return a;
      }
    }
    return legal.firstWhere((a) => a is DrawStock || a is PassUpcard);
  }
}
