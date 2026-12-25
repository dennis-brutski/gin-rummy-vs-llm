import 'dart:math';

import 'actions.dart';
import 'card.dart';
import 'fast_hand.dart';
import 'melds.dart';
import 'scoring.dart';

/// Where the current hand stands.
enum Phase { upcard, draw, discard, handOver, gameOver }

/// A hand is a draw after this many turns in a row, over both players, in
/// which nobody drew from the stock.
const maxTurnsWithoutStockDraw = 20;

/// A hand is a draw when a card is thrown with this many cards or fewer left
/// in the stock.
const stockLeftAtDraw = 2;

/// The most deadwood points a player may knock with.
const mostKnockDeadwood = 10;

/// An immutable game position. Advance it with [apply] and [nextHand].
final class GameState {
  GameState._({
    required this.seed,
    required this.handNo,
    required this.dealer,
    required this.turn,
    required this.phase,
    required List<List<Card>> hands,
    required List<Card> stock,
    required List<Card> discardPile,
    required List<int> scores,
    required List<int> handsWon,
    required List<({int seat, Action action})> history,
    required this.takenThisTurn,
    required this.lastHand,
    required List<int>? finalScores,
  }) : hands = List.unmodifiable([
         for (final h in hands) List<Card>.unmodifiable(h),
       ]),
       stock = List.unmodifiable(stock),
       discardPile = List.unmodifiable(discardPile),
       scores = List.unmodifiable(scores),
       handsWon = List.unmodifiable(handsWon),
       history = List.unmodifiable(history),
       finalScores = finalScores == null
           ? null
           : List.unmodifiable(finalScores);

  /// Any position, unchecked. For tests and position sets only.
  GameState.debug({
    required int seed,
    required int handNo,
    required int dealer,
    required int turn,
    required Phase phase,
    required List<List<Card>> hands,
    required List<Card> stock,
    required List<Card> discardPile,
    required List<int> scores,
    required List<int> handsWon,
    required List<({int seat, Action action})> history,
    required Card? takenThisTurn,
    required HandResult? lastHand,
    required List<int>? finalScores,
  }) : this._(
         seed: seed,
         handNo: handNo,
         dealer: dealer,
         turn: turn,
         phase: phase,
         hands: hands,
         stock: stock,
         discardPile: discardPile,
         scores: scores,
         handsWon: handsWon,
         history: history,
         takenThisTurn: takenThisTurn,
         lastHand: lastHand,
         finalScores: finalScores,
       );

  final int seed;

  /// 1-based number of the current hand.
  final int handNo;
  final int dealer;

  /// The seat to act.
  final int turn;
  final Phase phase;

  /// Index = seat.
  final List<List<Card>> hands;

  /// Top = last.
  final List<Card> stock;

  /// Top = last.
  final List<Card> discardPile;
  final List<int> scores;
  final List<int> handsWon;

  /// Moves of the current hand only.
  final List<({int seat, Action action})> history;

  /// The card taken from the discard pile (or the upcard) this turn; it may
  /// not be discarded this turn.
  final Card? takenThisTurn;

  /// The result of the most recently finished hand.
  final HandResult? lastHand;

  /// Set at game over: scores plus game bonus (100) and 25 per hand won.
  final List<int>? finalScores;

  /// Whether the current hand has ended, also when that ended the game.
  bool get isHandOver => phase == Phase.handOver || phase == Phase.gameOver;

  GameState _copy({
    int? turn,
    Phase? phase,
    List<List<Card>>? hands,
    List<Card>? stock,
    List<Card>? discardPile,
    List<int>? scores,
    List<int>? handsWon,
    List<({int seat, Action action})>? history,
    Card? takenThisTurn,
    HandResult? lastHand,
    List<int>? finalScores,
  }) => GameState._(
    seed: seed,
    handNo: handNo,
    dealer: dealer,
    turn: turn ?? this.turn,
    phase: phase ?? this.phase,
    hands: hands ?? this.hands,
    stock: stock ?? this.stock,
    discardPile: discardPile ?? this.discardPile,
    scores: scores ?? this.scores,
    handsWon: handsWon ?? this.handsWon,
    history: history ?? this.history,
    takenThisTurn: takenThisTurn,
    lastHand: lastHand ?? this.lastHand,
    finalScores: finalScores ?? this.finalScores,
  );
}

/// Hand 1 of a new game: seat 1 deals, seat 0 is offered the upcard.
GameState newGame(int seed) => _deal(
  seed: seed,
  handNo: 1,
  dealer: 1,
  scores: const [0, 0],
  handsWon: const [0, 0],
  lastHand: null,
);

/// The next hand after [s] (which must be in [Phase.handOver]): the dealer
/// switches, scores carry over.
GameState nextHand(GameState s) {
  if (s.phase != Phase.handOver) {
    throw StateError('nextHand needs phase handOver, not ${s.phase.name}');
  }
  return _deal(
    seed: s.seed,
    handNo: s.handNo + 1,
    dealer: 1 - s.dealer,
    scores: s.scores,
    handsWon: s.handsWon,
    lastHand: s.lastHand,
  );
}

GameState _deal({
  required int seed,
  required int handNo,
  required int dealer,
  required List<int> scores,
  required List<int> handsWon,
  required HandResult? lastHand,
}) {
  final deck = fullDeck()..shuffle(Random(seed * 1000 + handNo));
  final nonDealer = 1 - dealer;
  final hands = [<Card>[], <Card>[]];
  for (var i = 0; i < 20; i++) {
    hands[i.isEven ? nonDealer : dealer].add(deck.removeLast());
  }
  final upcard = deck.removeLast();
  return GameState._(
    seed: seed,
    handNo: handNo,
    dealer: dealer,
    turn: nonDealer,
    phase: Phase.upcard,
    hands: hands,
    stock: deck,
    discardPile: [upcard],
    scores: scores,
    handsWon: handsWon,
    history: const [],
    takenThisTurn: null,
    lastHand: lastHand,
    finalScores: null,
  );
}

/// Every card in hands, stock and discard pile (always 52).
int cardsInPlay(GameState s) =>
    s.hands[0].length +
    s.hands[1].length +
    s.stock.length +
    s.discardPile.length;

/// The legal actions for the seat to act; empty once the hand is over.
List<Action> legalActions(GameState s) {
  switch (s.phase) {
    case Phase.upcard:
      return [TakeUpcard(s.discardPile.last), PassUpcard()];
    case Phase.draw:
      final h = s.history;
      final bothPassed =
          h.length >= 2 &&
          h[h.length - 1].action is PassUpcard &&
          h[h.length - 2].action is PassUpcard;
      return [
        const DrawStock(),
        if (!bothPassed && s.discardPile.isNotEmpty)
          TakeDiscard(s.discardPile.last),
      ];
    case Phase.discard:
      final hand = s.hands[s.turn];
      final bits = cardsToBits(hand);
      return [
        if (deadwoodOf(bits) == 0) const BigGin(),
        for (final c in hand)
          if (c != s.takenThisTurn) ...[Discard(c), ..._knockOrGin(bits, c)],
      ];
    case Phase.handOver:
    case Phase.gameOver:
      return const [];
  }
}

/// The knock or gin that throwing [discard] from [hand], as bits, allows.
List<Action> _knockOrGin(int hand, Card discard) {
  final deadwood = deadwoodOf(hand & ~cardToBit(discard));
  if (deadwood == 0) return [Gin(discard)];
  if (deadwood <= mostKnockDeadwood) return [Knock(discard)];
  return const [];
}

/// Whether the seat to act may play [a] in [s]: [a] is in [legalActions],
/// or it is a [Knock] with melds whose plain knock is, and whose melds are
/// valid, share no card, come from the hand without the discard and leave
/// [mostKnockDeadwood] or less.
bool isLegal(GameState s, Action a) {
  final legal = legalActions(s);
  if (a case Knock(:final discard, melds: final melds?)) {
    if (!legal.contains(Knock(discard)) || melds.isEmpty) return false;
    if (!melds.every(isMeld)) return false;
    final rest = [
      for (final c in s.hands[s.turn])
        if (c != discard) c,
    ];
    final used = [for (final m in melds) ...m];
    if (used.toSet().length != used.length) return false;
    if (!used.every(rest.contains)) return false;
    final deadwood = rest
        .where((c) => !used.contains(c))
        .fold(0, (sum, c) => sum + c.points);
    return deadwood <= mostKnockDeadwood;
  }
  return legal.contains(a);
}

/// [s] after the seat to act plays [a].
///
/// Throws an [ArgumentError] if [a] is not legal ([isLegal]).
GameState apply(GameState s, Action a) {
  if (!isLegal(s, a)) {
    throw ArgumentError.value(a.id, 'action', 'not legal in this position');
  }
  final seat = s.turn;
  final history = [...s.history, (seat: seat, action: a)];
  final hands = [for (final h in s.hands) List.of(h)];
  final discardPile = List.of(s.discardPile);
  final stock = List.of(s.stock);

  switch (a) {
    case TakeUpcard(:final card) || TakeDiscard(:final card):
      discardPile.removeLast();
      hands[seat].add(card);
      return s._copy(
        phase: Phase.discard,
        hands: hands,
        discardPile: discardPile,
        history: history,
        takenThisTurn: card,
      );
    case PassUpcard():
      final dealerPassed = seat == s.dealer;
      return s._copy(
        turn: 1 - seat,
        phase: dealerPassed ? Phase.draw : Phase.upcard,
        history: history,
      );
    case DrawStock():
      hands[seat].add(stock.removeLast());
      return s._copy(
        phase: Phase.discard,
        hands: hands,
        stock: stock,
        history: history,
      );
    case Discard(:final card):
      hands[seat].remove(card);
      discardPile.add(card);
      final drawn =
          stock.length <= stockLeftAtDraw ||
          turnsWithoutStockDraw(history) >= maxTurnsWithoutStockDraw;
      return s._copy(
        turn: drawn ? seat : 1 - seat,
        phase: drawn ? Phase.handOver : Phase.draw,
        hands: hands,
        discardPile: discardPile,
        history: history,
        lastHand: drawn ? HandResult.drawn : null,
      );
    case Knock(:final discard) || Gin(:final discard):
      hands[seat].remove(discard);
      discardPile.add(discard);
      return _endHand(
        s,
        a is Knock ? EndKind.knock : EndKind.gin,
        hands,
        discardPile,
        history,
        knockerMelds: a is Knock ? a.melds : null,
      );
    case BigGin():
      return _endHand(s, EndKind.bigGin, hands, discardPile, history);
  }
}

/// The turns since the last stock draw in [history], or since the deal, that
/// took the discard or the upcard. A passed upcard is no turn.
int turnsWithoutStockDraw(List<({int seat, Action action})> history) => history
    .reversed
    .takeWhile((move) => move.action is! DrawStock)
    .where((move) => move.action is TakeDiscard || move.action is TakeUpcard)
    .length;

GameState _endHand(
  GameState s,
  EndKind kind,
  List<List<Card>> hands,
  List<Card> discardPile,
  List<({int seat, Action action})> history, {
  List<List<Card>>? knockerMelds,
}) {
  final knocker = s.turn;
  final result = scoreHand(
    knocker: knocker,
    knockerHand: hands[knocker],
    defenderHand: hands[1 - knocker],
    kind: kind,
    knockerMelds: knockerMelds,
  );
  final winner = result.winner!;
  final scores = List.of(s.scores)..[winner] += result.points;
  final handsWon = List.of(s.handsWon)..[winner] += 1;
  final over = scores[winner] >= 100;
  return s._copy(
    phase: over ? Phase.gameOver : Phase.handOver,
    hands: hands,
    discardPile: discardPile,
    scores: scores,
    handsWon: handsWon,
    history: history,
    lastHand: result,
    finalScores: over
        ? [
            for (var seat = 0; seat < 2; seat++)
              scores[seat] + 25 * handsWon[seat] + (seat == winner ? 100 : 0),
          ]
        : null,
  );
}
