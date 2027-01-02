import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/move_facts.dart';

import 'search_player.dart';

/// Moves, and for each the chance to win the game (0 to 1) and how the hand
/// goes on.
typedef JudgedMoves = ({
  List<Action> moves,
  List<double> chances,
  List<Forecast> forecasts,
});

/// [card] as rank and suit in letters: `Th`, `As`.
String cardCode(Card card) =>
    '${'A23456789TJQK'[card.rank - 1]}${card.suit.name[0]}';

/// Everything one seat saw and did in one hand, as a line of the format that
/// `record_worksheets.dart` writes.
final class WorksheetHand {
  /// The hand that begins with [start], as [seat] sees it.
  WorksheetHand(GameState start, this.seat)
    : _seed = start.seed,
      _hand = start.handNo,
      _scores = [start.scores[seat], start.scores[1 - seat]] {
    _saw(['up', cardCode(start.discardPile.last)]);
  }

  final int seat;
  final int _seed;
  final int _hand;
  final List<int> _scores;
  final _steps = <Map<String, Object?>>[];

  /// Whether the seat had a real decision.
  bool get hasSheet => _steps.any((step) => step.containsKey('sheet'));

  /// Adds [move] of either seat, which led from [before] to [after]. At a real
  /// decision of this seat, [sheet] has the moves it compared, and [judge] all
  /// its moves if they were judged too.
  void add(
    GameState before,
    Action move,
    GameState after, {
    JudgedMoves? sheet,
    JudgedMoves? judge,
  }) {
    if (before.turn != seat) {
      // Players learn how a hand ended, but have nothing to do after it.
      if (!after.isHandOver) _saw(['opp', ...moveWords(move)]);
      return;
    }
    _steps.add({
      'do': moveWords(move),
      if (sheet != null)
        'sheet': _sheet(SeatKnowledge.of(viewFor(before, seat)), sheet, judge),
    });
    if (move is DrawStock) _saw(['+', cardCode(before.stock.last)]);
  }

  Map<String, Object?> toJson() => {
    'seed': _seed,
    'hand': _hand,
    'seat': seat,
    'scores': _scores,
    'steps': _steps,
  };

  void _saw(List<String> what) => _steps.add({'saw': what});
}

Map<String, Object?> _sheet(
  SeatKnowledge seen,
  JudgedMoves sheet,
  JudgedMoves? judge,
) {
  final hand = bitsToCards(seen.hand);
  final melds = [for (final meld in bestMelds(hand).melds) cardsToBits(meld)]
    ..sort((a, b) => (a & -a).compareTo(b & -b));
  return {
    'hand': _codes(seen.hand),
    'melds': [for (final meld in melds) _codes(meld)],
    'holds': _codes(seen.opponentHolds),
    ..._judged(seen, sheet),
    if (judge != null) 'judge': _judged(seen, judge),
  };
}

Map<String, Object?> _judged(SeatKnowledge seen, JudgedMoves judged) => {
  'moves': [for (final move in judged.moves) moveWords(move)],
  'facts': [
    for (final move in judged.moves)
      if (factsAfter(seen, move) case (
        :final deadwood,
        :final useful,
        :final danger,
        :final knock,
        :final gin,
        :final next,
      ))
        [deadwood, useful, danger, knock, gin, next],
  ],
  'forecasts': [
    for (final (:won, :gain, :loss) in judged.forecasts) [won, gain, loss],
  ],
  'chances': judged.chances,
};

/// The cards in [bits], in deck order.
List<String> _codes(int bits) => [
  for (final card in bitsToCards(bits)) cardCode(card),
];

/// [move] as the words of a step.
List<String> moveWords(Action move) => switch (move) {
  DrawStock() => const ['stock'],
  TakeUpcard() || TakeDiscard() => const ['take'],
  PassUpcard() => const ['pass'],
  Discard(:final card) => [cardCode(card)],
  Knock(:final discard) => ['knock', cardCode(discard)],
  Gin(:final discard) => ['gin', cardCode(discard)],
  BigGin() => const ['gin'],
};
