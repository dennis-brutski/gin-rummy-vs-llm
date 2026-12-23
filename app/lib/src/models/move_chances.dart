import 'package:gin_engine/gin_engine.dart';

/// [chance] (0 to 1) in whole percent: `62%`, `<1%` below 0.5% and `>99%` from
/// 99.5%.
String chanceText(double chance) {
  if (chance < 0.005) return '<1%';
  if (chance >= 0.995) return '>99%';
  return '${(chance * 100).round()}%';
}

/// What a move shows of the bot's view: a [chance] (0 to 1) and whether it is
/// the move the bot would play ([best]). The chance is how likely the Neural
/// bot is to choose the move or, with [toWin], your chance to win the game
/// after it, as the Thinking Neural bot sees it.
final class MoveChance {
  const MoveChance(this.chance, {this.best = false, this.toWin = false});

  final double chance;
  final bool toWin;
  final bool best;

  /// The chip's text.
  String get text => chanceText(chance);

  /// What a screen reader adds to the move's value.
  String get semantics => toWin
      ? "$text to win${best ? ", Thinking Neural bot's move" : ''}"
      : "Neural bot $text${best ? ", Neural bot's move" : ''}";
}

/// The chances of your legal moves, placed where each move is made: the stock,
/// the discard pile, a card of your hand or a button.
final class MoveChances {
  const MoveChances(this.chances, this.move, {this.toWin = false});

  /// How likely the Neural bot is to choose each legal move, together 1; or,
  /// with [toWin], your chance to win the game after each move that the
  /// Thinking Neural bot compared.
  final Map<Action, double> chances;

  /// The move the bot would play.
  final Action move;
  final bool toWin;

  /// The chip of [a] when it is legal.
  MoveChance? _chip(Action a) => switch (chances[a]) {
    final chance? => MoveChance(chance, best: a == move, toWin: toWin),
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

  /// Only discarding [card]; marked also when the bot would knock or go gin
  /// with it. With [toWin] it is then the chance of that knock or gin: a mark
  /// on a lower chance than another card's would look wrong.
  MoveChance? card(Card card) {
    final chip = _chip(Discard(card));
    final ends = switch (move) {
      Knock(:final discard) || Gin(:final discard) => discard == card,
      _ => false,
    };
    if (!ends) return chip;
    if (toWin) return _chip(move);
    return chip == null ? null : MoveChance(chip.chance, best: true);
  }

  /// A knock, gin or big gin on its button; null for any other move.
  MoveChance? button(Action a) => switch (a) {
    Knock() || Gin() || BigGin() => _chip(a),
    _ => null,
  };
}
