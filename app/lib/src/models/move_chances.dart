import 'package:gin_engine/gin_engine.dart';

/// [chance] (0 to 1) in whole percent: `62%`, `<1%` below 0.5% and `>99%` from
/// 99.5%.
String chanceText(double chance) {
  if (chance < 0.005) return '<1%';
  if (chance >= 0.995) return '>99%';
  return '${(chance * 100).round()}%';
}

/// What a move shows of the Neural bot's view: how likely its network is to
/// choose the move ([chance], 0 to 1; not a chance to win) and whether it is
/// the move the bot would play ([best]).
final class MoveChance {
  const MoveChance(this.chance, {this.best = false});

  final double chance;
  final bool best;

  /// The chip's text.
  String get text => chanceText(chance);

  /// What a screen reader adds to the move's value.
  String get semantics => "Neural bot $text${best ? ", Neural bot's move" : ''}";
}

/// How likely the Neural bot is to choose each of your legal moves, placed
/// where each move is made: the stock, the discard pile, a card of your hand
/// or a button.
final class MoveChances {
  const MoveChances(this.chances, this.move);

  /// The chance of each legal move; together they are 1.
  final Map<Action, double> chances;

  /// The move the Neural bot would play.
  final Action move;

  /// The chip of [a] when it is legal.
  MoveChance? _chip(Action a) => switch (chances[a]) {
    final chance? => MoveChance(chance, best: a == move),
    null => null,
  };

  /// Drawing from the stock, or passing the upcard.
  MoveChance? get stock {
    for (final a in chances.keys) {
      if (a is DrawStock || a is PassUpcard) return _chip(a);
    }
    return null;
  }

  /// Taking the top of the discard pile, or the upcard.
  MoveChance? get pile {
    for (final a in chances.keys) {
      if (a is TakeDiscard || a is TakeUpcard) return _chip(a);
    }
    return null;
  }

  /// Only discarding [card]; marked also when the Neural bot would knock or go
  /// gin with it.
  MoveChance? card(Card card) {
    final chip = _chip(Discard(card));
    if (chip == null || chip.best) return chip;
    final best = switch (move) {
      Knock(:final discard) || Gin(:final discard) => discard == card,
      _ => false,
    };
    return best ? MoveChance(chip.chance, best: true) : chip;
  }

  /// A knock, gin or big gin on its button; null for any other move.
  MoveChance? button(Action a) => switch (a) {
    Knock() || Gin() || BigGin() => _chip(a),
    _ => null,
  };
}
