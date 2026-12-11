import 'actions.dart';
import 'card.dart';
import 'game.dart';

/// What one seat may see: its own hand and the public state. Never the
/// opponent's hand or the stock.
final class PlayerView {
  PlayerView({
    required this.seat,
    required List<Card> hand,
    required List<Card> discardPile,
    required this.stockCount,
    required List<({int seat, Action action})> history,
    required List<int> scores,
    required this.phase,
    required this.handNo,
    required this.takenThisTurn,
  }) : hand = List.unmodifiable(hand),
       discardPile = List.unmodifiable(discardPile),
       history = List.unmodifiable(history),
       scores = List.unmodifiable(scores);

  final int seat;
  final List<Card> hand;

  /// Top = last.
  final List<Card> discardPile;
  final int stockCount;

  /// Moves of the current hand only.
  final List<({int seat, Action action})> history;
  final List<int> scores;
  final Phase phase;
  final int handNo;

  /// The card taken from the discard pile (or the upcard) this turn; it may
  /// not be discarded this turn.
  final Card? takenThisTurn;
}

/// [s] as seen by [seat].
PlayerView viewFor(GameState s, int seat) => PlayerView(
  seat: seat,
  hand: s.hands[seat],
  discardPile: s.discardPile,
  stockCount: s.stock.length,
  history: s.history,
  scores: s.scores,
  phase: s.phase,
  handNo: s.handNo,
  takenThisTurn: s.takenThisTurn,
);
