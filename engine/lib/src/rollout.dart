import 'actions.dart';
import 'bots/net_layout.dart';
import 'card.dart';
import 'fast_hand.dart';
import 'game.dart';
import 'known_cards.dart';
import 'scoring.dart';
import 'view.dart';

/// Chooses a legal move for the seat to act in a [FastHand] (see
/// `rollout_moves.dart`).
typedef MoveChoice = int Function(FastHand hand);

/// Where in a turn a hand stands.
enum _TurnPoint {
  /// The upcard is offered to the non-dealer.
  upcard(Phase.upcard),

  /// The non-dealer has passed; the upcard is offered to the dealer.
  dealerUpcard(Phase.upcard),

  /// To draw from the stock or take the discard.
  draw(Phase.draw),

  /// Both have passed the upcard: to draw from the stock only.
  stockDraw(Phase.draw),

  /// To throw a card or end the hand.
  discard(Phase.discard),

  over(Phase.handOver);

  const _TurnPoint(this.phase);

  final Phase phase;
}

/// The discard pile: its top [card], the pile [below] it, and all its cards as
/// [bits]. It never changes, so copies of a hand share it.
final class _Pile {
  _Pile(this.card, this.below) : bits = card | (below?.bits ?? 0);

  final int card;
  final _Pile? below;
  final int bits;
}

/// One hand by the rules of `GameState`, on cards as bits (see
/// `fast_hand.dart`), to play hands out fast: it does not check that a move is
/// legal. Moves are the numbers of [NetOutput].
final class FastHand {
  FastHand._(
    this._turn,
    this._point,
    this._hands,
    this._stock,
    this._stockCount,
    this._pile,
    this._thrown,
    this._taken,
    this._turnsWithoutStockDraw,
    this._scores,
    this._shown,
  );

  /// The hand as the player of [view] sees it, with [legal] its legal moves,
  /// if the opponent holds [opponent] and the cards of [stock] are left, the
  /// top one last. [stock] is not changed.
  ///
  /// Only a hand [forNetwork] keeps what the moves show ([shown]).
  factory FastHand.of(
    PlayerView view,
    List<Action> legal, {
    required int opponent,
    required List<int> stock,
    bool forNetwork = false,
  }) {
    final hand = cardsToBits(view.hand);
    return FastHand._(
      view.seat,
      switch (view.phase) {
        Phase.upcard =>
          view.history.isEmpty ? _TurnPoint.upcard : _TurnPoint.dealerUpcard,
        Phase.draw =>
          legal.any((a) => a is TakeDiscard)
              ? _TurnPoint.draw
              : _TurnPoint.stockDraw,
        Phase.discard => _TurnPoint.discard,
        Phase.handOver || Phase.gameOver => throw ArgumentError.value(
          view.phase.name,
          'view',
          'the hand is over',
        ),
      },
      view.seat == 0 ? [hand, opponent] : [opponent, hand],
      stock,
      stock.length,
      _pileOf(view.discardPile),
      view.history.where((m) => m.action is Discard).length,
      switch (view.takenThisTurn) {
        final card? => cardsToBits([card]),
        null => 0,
      },
      turnsWithoutStockDraw(view.history),
      view.scores,
      forNetwork ? shownCards(view.history) : null,
    );
  }

  /// The hand just dealt in [s], before any move.
  factory FastHand.dealt(GameState s) {
    assert(s.phase == Phase.upcard && s.history.isEmpty, 'moves were made');
    return FastHand._(
      s.turn,
      _TurnPoint.upcard,
      [for (final hand in s.hands) cardsToBits(hand)],
      [
        for (final card in s.stock) cardsToBits([card]),
      ],
      s.stock.length,
      _pileOf(s.discardPile),
      0,
      0,
      0,
      s.scores,
      null,
    );
  }

  static _Pile? _pileOf(List<Card> cards) {
    _Pile? pile;
    for (final card in cards) {
      pile = _Pile(cardsToBits([card]), pile);
    }
    return pile;
  }

  int _turn;
  _TurnPoint _point;

  /// By seat.
  final List<int> _hands;

  /// Shared by all copies; only [_stockCount] changes.
  final List<int> _stock;
  int _stockCount;
  _Pile? _pile;
  int _thrown;
  int _taken;

  /// As [turnsWithoutStockDraw] counts them.
  int _turnsWithoutStockDraw;
  final List<int> _scores;
  final ShownCards? _shown;
  int? _points;

  /// The seat to act.
  int get turn => _turn;

  /// Where the hand stands; [Phase.handOver] also when it ends the game.
  Phase get phase => _point.phase;

  /// The cards of the seat to act.
  int get hand => _hands[_turn];

  /// All cards of the discard pile.
  int get pile => _pile?.bits ?? 0;

  /// The top card of the discard pile; 0 if it is empty.
  int get top => _pile?.card ?? 0;

  /// Whether the seat to act may take [top].
  bool get mayTake => switch (_point) {
    _TurnPoint.upcard ||
    _TurnPoint.dealerUpcard ||
    _TurnPoint.draw => _pile != null,
    _TurnPoint.stockDraw || _TurnPoint.discard || _TurnPoint.over => false,
  };

  int get stockCount => _stockCount;

  /// How many cards both seats have thrown.
  int get thrown => _thrown;

  /// The card taken this turn, which may not be thrown; 0 if there is none.
  int get taken => _taken;

  /// The game scores before the hand, by seat.
  List<int> get scores => _scores;

  /// What the moves have shown; null unless the hand is played for the network.
  ShownCards? get shown => _shown;

  /// What the hand brought seat 0, negative if seat 1 won and 0 for a draw;
  /// null while it is going on.
  int? get points => _points;

  FastHand copy() => FastHand._(
    _turn,
    _point,
    List.of(_hands),
    _stock,
    _stockCount,
    _pile,
    _thrown,
    _taken,
    _turnsWithoutStockDraw,
    _scores,
    switch (_shown) {
      (:final known, :final threw, :final refused) => (
        known: List.of(known),
        threw: List.of(threw),
        refused: List.of(refused),
      ),
      null => null,
    },
  ).._points = _points;

  /// The legal moves of the seat to act.
  List<int> legalMoves() {
    switch (_point) {
      case _TurnPoint.upcard || _TurnPoint.dealerUpcard:
        return [NetOutput.take.start, NetOutput.pass.start];
      case _TurnPoint.draw || _TurnPoint.stockDraw:
        return [NetOutput.drawStock.start, if (mayTake) NetOutput.take.start];
      case _TurnPoint.discard:
        final moves = [if (deadwoodOf(hand) == 0) NetOutput.bigGin.start];
        for (var rest = hand & ~_taken; rest != 0; rest &= rest - 1) {
          final card = rest & -rest;
          final index = card.bitLength - 1;
          moves.add(NetOutput.discard.start + index);
          final deadwood = deadwoodOf(hand & ~card);
          if (deadwood == 0) {
            moves.add(NetOutput.gin.start + index);
          } else if (deadwood <= mostKnockDeadwood) {
            moves.add(NetOutput.knock.start + index);
          }
        }
        return moves;
      case _TurnPoint.over:
        return const [];
    }
  }

  /// Plays [move], which must be legal, for the seat to act.
  void play(int move) {
    if (move == NetOutput.drawStock.start) {
      _drawStock();
    } else if (move == NetOutput.pass.start) {
      _pass();
    } else if (move == NetOutput.take.start) {
      _take();
    } else if (move < NetOutput.knock.start) {
      _throw(1 << (move - NetOutput.discard.start));
    } else if (move < NetOutput.gin.start) {
      _end(EndKind.knock, 1 << (move - NetOutput.knock.start));
    } else if (move < NetOutput.bigGin.start) {
      _end(EndKind.gin, 1 << (move - NetOutput.gin.start));
    } else {
      _end(EndKind.bigGin, 0);
    }
  }

  /// Plays the hand to its end, both seats as [choose] says, and returns its
  /// points: positive if [seat] wins, negative if the other does, 0 for a
  /// draw.
  int playOut(MoveChoice choose, int seat) {
    while (_points == null) {
      play(choose(this));
    }
    return seat == 0 ? _points! : -_points!;
  }

  void _drawStock() {
    // After two passes nothing is on offer, so nothing is refused.
    if (_point == _TurnPoint.draw) _shown?.refused[_turn] |= top;
    _hands[_turn] |= _stock[--_stockCount];
    _turnsWithoutStockDraw = 0;
    _point = _TurnPoint.discard;
  }

  void _pass() {
    _turn = 1 - _turn;
    _point = _point == _TurnPoint.upcard
        ? _TurnPoint.dealerUpcard
        : _TurnPoint.stockDraw;
  }

  void _take() {
    final _Pile(:card, :below) = _pile!;
    _pile = below;
    _taken = card;
    _hands[_turn] |= card;
    _shown?.known[_turn] |= card;
    _turnsWithoutStockDraw++;
    _point = _TurnPoint.discard;
  }

  void _throw(int card) {
    _hands[_turn] &= ~card;
    if (_shown case (:final known, :final threw, refused: _)) {
      known[_turn] &= ~card;
      threw[_turn] |= card;
    }
    _pile = _Pile(card, _pile);
    _thrown++;
    _taken = 0;
    _turn = 1 - _turn;
    if (_stockCount <= stockLeftAtDraw ||
        _turnsWithoutStockDraw >= maxTurnsWithoutStockDraw) {
      _over(0);
    } else {
      _point = _TurnPoint.draw;
    }
  }

  void _end(EndKind kind, int thrown) {
    final result = scoreHand(
      knocker: _turn,
      knockerHand: bitsToCards(hand & ~thrown),
      defenderHand: bitsToCards(_hands[1 - _turn]),
      kind: kind,
    );
    _over(result.winner == 0 ? result.points : -result.points);
  }

  void _over(int points) {
    _points = points;
    _point = _TurnPoint.over;
  }
}
