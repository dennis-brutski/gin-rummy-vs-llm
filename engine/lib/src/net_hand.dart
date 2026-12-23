import 'dart:math';
import 'dart:typed_data';

import 'actions.dart';
import 'bots/net_layout.dart';
import 'bots/net_player.dart';
import 'careful_rules.dart';
import 'fast_hand.dart';
import 'game.dart';
import 'known_cards.dart';
import 'scoring.dart';
import 'view.dart';

/// One hand on cards as bits (see `fast_hand.dart`), with all that the network
/// of [NetPlayer] needs to see, to play hands out fast. Moves are outputs of
/// the network ([netActionIndex]).
final class FastHand {
  FastHand._({
    required this._turn,
    required this._phase,
    required this._mustDraw,
    required this._passes,
    required this._hands,
    required this._stock,
    required this._stockCount,
    required this._pile,
    required this._thrown,
    required this._turnsWithoutStockDraw,
    required this._offered,
    required this._taken,
    required this._shown,
    required this._scores,
  });

  /// The hand as the player of [view] sees it, with [legal] its legal moves,
  /// if the opponent holds [opponent] and the cards of [stock] are left, the
  /// top one last.
  factory FastHand.of(
    PlayerView view,
    List<Action> legal, {
    required int opponent,
    required List<int> stock,
  }) {
    final hand = cardsToBits(view.hand);
    return FastHand._(
      turn: view.seat,
      phase: view.phase,
      mustDraw: view.phase == Phase.draw && legal.length == 1,
      passes: view.history.where((m) => m.action is PassUpcard).length,
      hands: view.seat == 0 ? [hand, opponent] : [opponent, hand],
      stock: stock,
      stockCount: stock.length,
      pile: [
        for (final card in view.discardPile) cardsToBits([card]),
      ],
      thrown: view.history.where((m) => m.action is Discard).length,
      turnsWithoutStockDraw: turnsWithoutStockDraw(view.history),
      offered: switch (view.history.lastOrNull?.action) {
        Discard(:final card) => cardsToBits([card]),
        _ => 0,
      },
      taken: switch (view.takenThisTurn) {
        final card? => cardsToBits([card]),
        null => 0,
      },
      shown: shownCards(view.history),
      scores: view.scores,
    );
  }

  int _turn;
  Phase _phase;

  /// After two passes: the first draw is from the stock.
  bool _mustDraw;
  int _passes;
  final List<int> _hands;

  /// Shared by all copies; only [_stockCount] changes.
  final List<int> _stock;
  int _stockCount;

  /// The discard pile, top last.
  final List<int> _pile;

  /// How many cards were thrown this hand.
  int _thrown;

  /// As the game counts them ([turnsWithoutStockDraw]).
  int _turnsWithoutStockDraw;

  /// The card the previous move threw, which drawing from the stock refuses.
  int _offered;

  /// The card taken this turn, which may not be thrown.
  int _taken;
  final ShownCards _shown;
  final List<int> _scores;
  int? _points;

  /// The seat to act.
  int get turn => _turn;

  /// What the hand brought seat 0, negative if seat 1 won; null while it is
  /// going on.
  int? get points => _points;

  int get _top => _pile.isEmpty ? 0 : _pile.last;

  int get _pileBits => _pile.fold(0, (bits, card) => bits | card);

  FastHand copy() => FastHand._(
    turn: _turn,
    phase: _phase,
    mustDraw: _mustDraw,
    passes: _passes,
    hands: List.of(_hands),
    stock: _stock,
    stockCount: _stockCount,
    pile: List.of(_pile),
    thrown: _thrown,
    turnsWithoutStockDraw: _turnsWithoutStockDraw,
    offered: _offered,
    taken: _taken,
    shown: (
      known: List.of(_shown.known),
      threw: List.of(_shown.threw),
      refused: List.of(_shown.refused),
    ),
    scores: _scores,
  ).._points = _points;

  /// The legal moves of the seat to act.
  List<int> legalMoves() {
    switch (_phase) {
      case Phase.upcard:
        return [NetOutput.take.start, NetOutput.pass.start];
      case Phase.draw:
        return [
          NetOutput.drawStock.start,
          if (!_mustDraw && _pile.isNotEmpty) NetOutput.take.start,
        ];
      case Phase.discard:
        final hand = _hands[_turn];
        final moves = [if (deadwoodOf(hand) == 0) NetOutput.bigGin.start];
        for (var rest = hand & ~_taken; rest != 0; rest &= rest - 1) {
          final card = rest & -rest;
          final index = card.bitLength - 1;
          moves.add(NetOutput.discard.start + index);
          final deadwood = deadwoodOf(hand & ~card);
          if (deadwood == 0) {
            moves.add(NetOutput.gin.start + index);
          } else if (deadwood <= 10) {
            moves.add(NetOutput.knock.start + index);
          }
        }
        return moves;
      case Phase.handOver || Phase.gameOver:
        return const [];
    }
  }

  /// What the network sees of the seat to act: [netFeatures] of its view.
  Float64List features() {
    final opponent = 1 - _turn;
    return netFeaturesOf(
      hand: _hands[_turn],
      pile: _pileBits,
      top: _top,
      known: _shown.known[opponent],
      threw: _shown.threw[opponent],
      refused: _shown.refused[opponent],
      taken: _taken,
      phase: _phase,
      mine: _scores[_turn],
      theirs: _scores[opponent],
      stockCount: _stockCount,
      thrown: _thrown,
      carefulMove: _carefulMove(),
    );
  }

  /// The move of Careful without reading the opponent, an input.
  int _carefulMove() {
    if (_phase != Phase.discard) {
      if (!_mustDraw && carefulTakes(_hands[_turn], _top)) {
        return NetOutput.take.start;
      }
      return _phase == Phase.upcard
          ? NetOutput.pass.start
          : NetOutput.drawStock.start;
    }
    final (:move, :card) = carefulThrow(
      hand: _hands[_turn],
      pile: _pileBits,
      thrown: _thrown,
      taken: _taken,
      highestScore: _scores.reduce(max),
    );
    final index = card.bitLength - 1;
    return switch (move) {
      CarefulMove.discard => NetOutput.discard.start + index,
      CarefulMove.knock => NetOutput.knock.start + index,
      CarefulMove.gin => NetOutput.gin.start + index,
      CarefulMove.bigGin => NetOutput.bigGin.start,
    };
  }

  /// The legal move that [net] scores highest, as [NetPlayer] plays.
  int choose(NetWeights net) {
    final moves = legalMoves();
    if (moves.length == 1) return moves.single;
    final scores = net.forward(features());
    return moves.reduce((best, m) => scores[m] > scores[best] ? m : best);
  }

  /// Plays [move], which must be legal, for the seat to act.
  void play(int move) {
    if (move == NetOutput.drawStock.start) {
      _shown.refused[_turn] |= _offered;
      _hands[_turn] |= _stock[--_stockCount];
      _mustDraw = false;
      _turnsWithoutStockDraw = 0;
      _offered = 0;
      _phase = Phase.discard;
    } else if (move == NetOutput.pass.start) {
      _turn = 1 - _turn;
      if (++_passes == 2) {
        _phase = Phase.draw;
        _mustDraw = true;
      }
    } else if (move == NetOutput.take.start) {
      _taken = _pile.removeLast();
      _hands[_turn] |= _taken;
      _shown.known[_turn] |= _taken;
      _turnsWithoutStockDraw++;
      _offered = 0;
      _phase = Phase.discard;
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

  void _throw(int card) {
    _hands[_turn] &= ~card;
    _shown.known[_turn] &= ~card;
    _shown.threw[_turn] |= card;
    _pile.add(card);
    _offered = card;
    _thrown++;
    _taken = 0;
    _turn = 1 - _turn;
    _phase = Phase.draw;
    // With two cards left in the stock the hand is a draw.
    if (_stockCount <= 2 ||
        _turnsWithoutStockDraw >= maxTurnsWithoutStockDraw) {
      _points = 0;
    }
  }

  void _end(EndKind kind, int thrown) {
    final result = scoreHand(
      knocker: _turn,
      knockerHand: bitsToCards(_hands[_turn] & ~thrown),
      defenderHand: bitsToCards(_hands[1 - _turn]),
      kind: kind,
    );
    _points = result.winner == 0 ? result.points : -result.points;
  }

  /// Plays the hand to its end, both seats as [net] chooses, and returns its
  /// points: positive if [seat] wins, negative if the other does, 0 for a
  /// draw.
  int playOut(NetWeights net, int seat) {
    while (_points == null) {
      play(choose(net));
    }
    return seat == 0 ? _points! : -_points!;
  }
}
