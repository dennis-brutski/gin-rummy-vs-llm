import 'dart:math';

import 'actions.dart';
import 'careful_options.dart';
import 'careful_rules.dart';
import 'fast_hand.dart';
import 'game.dart';
import 'scoring.dart';

/// Where in a turn a hand stands.
enum TurnPoint {
  /// The upcard is offered to the non-dealer.
  upcard,

  /// The non-dealer has passed; the upcard is offered to the dealer.
  dealerUpcard,

  /// To draw from the stock or take the discard.
  draw,

  /// Both have passed the upcard: to draw from the stock only.
  stockDraw,

  /// To throw a card or end the hand.
  discard,
}

/// One hand being played, on cards as bits (see `fast_hand.dart`). Far faster
/// than `GameState`, and it does not check that a move is legal.
final class HandInPlay {
  /// [hands] by seat. [stock] has one card per entry, its top last, and is not
  /// changed. [top] is the top card of [pile], [thrown] the number of cards
  /// both seats have thrown so far, [turnsWithoutStockDraw] the count the game
  /// ends a hand by ([maxTurnsWithoutStockDraw]), and [taken] the card that may
  /// not be thrown this turn. [scores] are the game scores before the hand, by
  /// seat, and [options] those of the Carefuls that [playOut] plays.
  HandInPlay({
    required int turn,
    required TurnPoint point,
    required List<int> hands,
    required List<int> stock,
    required int pile,
    required int top,
    required int thrown,
    required int turnsWithoutStockDraw,
    int taken = 0,
    List<int> scores = const [0, 0],
    CarefulOptions options = const CarefulOptions(),
  }) : this._(
         turn,
         point,
         List.of(hands),
         stock,
         stock.length,
         pile,
         top,
         thrown,
         turnsWithoutStockDraw,
         taken,
         null,
         scores.reduce(max),
         options,
       );

  HandInPlay._(
    this._turn,
    this._point,
    this._hands,
    this._stock,
    this._stockCount,
    this._pile,
    this._top,
    this._thrown,
    this._turnsWithoutStockDraw,
    this._taken,
    this._points,
    this._highestScore,
    this._options,
  );

  int _turn;
  TurnPoint _point;
  final List<int> _hands;
  final List<int> _stock;
  int _stockCount;
  int _pile;
  int _top;
  int _thrown;
  int _turnsWithoutStockDraw;
  int _taken;

  /// What the hand brought seat 0; null while it is going on.
  int? _points;

  /// The higher game score before the hand; it does not change during it.
  final int _highestScore;
  final CarefulOptions _options;

  HandInPlay copy() => HandInPlay._(
    _turn,
    _point,
    List.of(_hands),
    _stock,
    _stockCount,
    _pile,
    _top,
    _thrown,
    _turnsWithoutStockDraw,
    _taken,
    _points,
    _highestScore,
    _options,
  );

  /// Plays [action], which must be legal, for the seat to act.
  void play(Action action) {
    switch (action) {
      case TakeUpcard() || TakeDiscard():
        _take();
      case PassUpcard():
        _pass();
      case DrawStock():
        _drawStock();
      case Discard(:final card):
        _throw(cardsToBits([card]));
      case Knock(:final discard):
        _end(EndKind.knock, cardsToBits([discard]));
      case Gin(:final discard):
        _end(EndKind.gin, cardsToBits([discard]));
      case BigGin():
        _end(EndKind.bigGin, 0);
    }
  }

  /// Plays the hand to its end, both seats as `CarefulPlayer(readsOpponent:
  /// false)` with the options given, and returns its points: positive if [seat] wins, negative if the
  /// other does, 0 for a draw.
  int playOut(int seat) {
    while (_points == null) {
      switch (_point) {
        case TurnPoint.upcard || TurnPoint.dealerUpcard:
          _wantsTop() ? _take() : _pass();
        case TurnPoint.draw:
          _wantsTop() ? _take() : _drawStock();
        case TurnPoint.stockDraw:
          _drawStock();
        case TurnPoint.discard:
          _throwAsCareful();
      }
    }
    return seat == 0 ? _points! : -_points!;
  }

  bool _wantsTop() => carefulTakes(_hands[_turn], _top);

  void _throwAsCareful() {
    final (:move, :card) = carefulThrow(
      hand: _hands[_turn],
      pile: _pile,
      thrown: _thrown,
      taken: _taken,
      options: _options,
      highestScore: _highestScore,
    );
    switch (move) {
      case CarefulMove.discard:
        _throw(card);
      case CarefulMove.knock:
        _end(EndKind.knock, card);
      case CarefulMove.gin:
        _end(EndKind.gin, card);
      case CarefulMove.bigGin:
        _end(EndKind.bigGin, card);
    }
  }

  void _take() {
    _hands[_turn] |= _top;
    _pile &= ~_top;
    _taken = _top;
    _turnsWithoutStockDraw++;
    _point = TurnPoint.discard;
  }

  void _pass() {
    _point = _point == TurnPoint.upcard
        ? TurnPoint.dealerUpcard
        : TurnPoint.stockDraw;
    _turn = 1 - _turn;
  }

  void _drawStock() {
    _hands[_turn] |= _stock[--_stockCount];
    _turnsWithoutStockDraw = 0;
    _point = TurnPoint.discard;
  }

  void _throw(int card) {
    _hands[_turn] &= ~card;
    _pile |= card;
    _top = card;
    _thrown++;
    _taken = 0;
    _turn = 1 - _turn;
    _point = TurnPoint.draw;
    if (_stockCount <= 2 ||
        _turnsWithoutStockDraw >= maxTurnsWithoutStockDraw) {
      _points = 0;
    }
  }

  void _end(EndKind kind, int card) {
    final result = scoreHand(
      knocker: _turn,
      knockerHand: bitsToCards(_hands[_turn] & ~card),
      defenderHand: bitsToCards(_hands[1 - _turn]),
      kind: kind,
    );
    _points = result.winner == 0 ? result.points : -result.points;
  }
}
