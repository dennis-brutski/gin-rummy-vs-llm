// What decided a finished hand: the cards or the player's moves. Moves are
// judged only from what the player saw; the luck of the cards is measured with
// all cards open.
import 'dart:math';

import 'actions.dart';
import 'bots/net_player.dart';
import 'bots/net_search_player.dart';
import 'card.dart';
import 'deal_results.dart';
import 'fast_hand.dart';
import 'game.dart';
import 'hand_deal.dart';
import 'net_weights.dart';
import 'rollout.dart';
import 'rollout_moves.dart';
import 'seat_knowledge.dart';
import 'view.dart';
import 'win_chances.dart';

/// Goes up when the same hand would get another review.
const handReviewVersion = 1;

/// The deals all candidates are played out on, and the new ones for the best
/// and the played move.
const _firstDeals = 60;
const _secondDeals = 300;

/// The least a costly move costs, and by how many standard errors.
const _leastCost = 0.02;
const _leastErrors = 2;

/// Playouts of a real card or deal, and the new deals it is compared with.
const _cardPlayouts = 128;
const _newDeals = 256;

/// A move of the reviewed player that cost at least 0.02. [move] is its place
/// among all moves of the hand, from 0. The chances are to win the game.
typedef CostlyMove = ({
  int move,
  Action played,
  Action better,
  double chancePlayed,
  double chanceBetter,
});

/// A part of the work that needs no other part. It can be sent to an isolate.
sealed class ReviewTask {
  ReviewTask({required this.seed});

  /// Where its random numbers come from.
  final int seed;
}

/// To judge the move [played] by what its player saw.
final class JudgedMove extends ReviewTask {
  JudgedMove({
    required this.view,
    required this.legal,
    required this.played,
    required this.move,
    required super.seed,
    required this.secondSeed,
  });

  final PlayerView view;
  final List<Action> legal;
  final Action played;

  /// Its place among all moves of the hand, from 0.
  final int move;

  /// The seed of the deals for the second look.
  final int secondSeed;
}

/// To measure the luck, for the player at [seat], of the card that is drawn
/// from the stock in [state].
final class DrawnCard extends ReviewTask {
  DrawnCard(this.state, {required this.seat, required super.seed});

  final GameState state;
  final int seat;
}

/// To measure the luck, for the player at [seat], of the hand just dealt in
/// [state].
final class DealtCards extends ReviewTask {
  DealtCards(this.state, {required this.seat, required super.seed});

  final GameState state;
  final int seat;
}

/// What a task found: a costly move or none, and the luck of a card for the
/// reviewed player (0 for a judged move).
typedef ReviewAnswer = ({CostlyMove? costly, double luck});

/// Answers tasks by playing hands out with the network [net] in both seats;
/// [dealing] imagines what a player could not see. The same task always gets
/// the same answer.
final class ReviewPlayouts {
  ReviewPlayouts({required this.net, required this.dealing})
    // It only names the moves to compare, which takes no random numbers.
    : _level3 = NetSearchPlayer.mega(net: net, dealing: dealing, seed: 0);

  final NetWeights net;
  final NetWeights dealing;
  final NetSearchPlayer _level3;

  ReviewAnswer answer(ReviewTask task) => switch (task) {
    JudgedMove() => (costly: _judge(task), luck: 0),
    DrawnCard() => (costly: null, luck: _luckOfDraw(task)),
    DealtCards() => (costly: null, luck: _luckOfDeal(task)),
  };

  CostlyMove? _judge(JudgedMove task) {
    final JudgedMove(:view, :played) = task;
    // Big gin counts as gin, which is legal whenever big gin is.
    final legal = [
      for (final action in task.legal)
        if (action is! BigGin) action,
    ];
    final gin = legal.whereType<Gin>().firstOrNull;
    final candidates = gin != null ? [gin] : _level3.compared(view, legal);
    // A knock with chosen melds is the same move as the plain one.
    final index = netActionIndex(played);
    var playedAt = candidates.indexWhere((a) => netActionIndex(a) == index);
    final moves = [...candidates, if (playedAt < 0) played];
    if (playedAt < 0) playedAt = moves.length - 1;

    final seen = SeatKnowledge.of(view);
    final first = _results(seen, legal, moves, _firstDeals, task.seed);
    var bestAt = playedAt;
    for (var i = 0; i < moves.length; i++) {
      if (first[i].sum > first[bestAt].sum) bestAt = i;
    }
    if (bestAt == playedAt) return null;

    // On new deals: the best move was partly just lucky on the first ones.
    final [best, own] = _results(
      seen,
      legal,
      [moves[bestAt], played],
      _secondDeals,
      task.secondSeed,
    );
    const steps = _secondDeals * WinChances.certain;
    final cost = (best.sum - own.sum) / steps;
    final error = errorOfDifference(best, own) / WinChances.certain;
    if (cost < _leastCost || cost <= _leastErrors * error) return null;
    return (
      move: task.move,
      played: played,
      better: moves[bestAt],
      chancePlayed: own.sum / steps,
      chanceBetter: best.sum / steps,
    );
  }

  /// For each of [moves] the chance to win the game after each of the same
  /// [deals] imagined deals, in the steps of [WinChances].
  List<List<int>> _results(
    SeatKnowledge seen,
    List<Action> legal,
    List<Action> moves,
    int deals,
    int seed,
  ) {
    final dealer = ViewDealer(seen, dealing, seed: seed);
    final results = [for (final _ in moves) <int>[]];
    for (var n = 0; n < deals; n++) {
      final (:hand, :stock) = dealer.deal(n);
      final start = FastHand.of(
        seen,
        legal,
        opponent: hand,
        stock: stock,
        forNetwork: true,
      );
      for (final (i, move) in moves.indexed) {
        results[i].add(
          _playOut(start.copy()..play(netActionIndex(move)), seen.view),
        );
      }
    }
    return results;
  }

  /// The chance of the player of [view] to win the game once [hand] is played
  /// to its end, in the steps of [WinChances]. Changes [hand].
  int _playOut(FastHand hand, PlayerView view) => winStepsAfter(
    hand.playOut(netMoves(net), view.seat),
    view,
    WinChances.neural,
  );

  double _luckOfDraw(DrawnCard task) {
    final DrawnCard(:state, :seat) = task;
    final random = Random(task.seed);
    final view = viewFor(state, seat);
    final mover = SeatKnowledge.of(viewFor(state, state.turn));
    final legal = legalActions(state);
    final opponent = cardsToBits(state.hands[1 - state.turn]);
    int chance(List<int> stock) => _playOut(
      FastHand.of(
        mover,
        legal,
        opponent: opponent,
        stock: stock,
        forNetwork: true,
      )..play(netActionIndex(const DrawStock())),
      view,
    );

    final below = [for (final card in state.stock) cardToBit(card)];
    final drawn = below.removeLast();
    final others = [...below]..shuffle(random);
    var sum = 0;
    for (var i = 0; i < _cardPlayouts; i++) {
      below.shuffle(random);
      final other = others[i % others.length];
      final swapped = [
        for (final card in below) card == other ? drawn : card,
        other,
      ];
      sum += chance([...below, drawn]) - chance(swapped);
    }
    // The drawn card is one of those that make the average.
    final n = state.stock.length;
    return sum / _cardPlayouts / WinChances.certain * (n - 1) / n;
  }

  double _luckOfDeal(DealtCards task) {
    final DealtCards(:state, :seat) = task;
    final random = Random(task.seed);
    final view = viewFor(state, seat);
    int chance(List<Card> first, List<Card> second, Card up, List<Card> stock) {
      final seen = SeatKnowledge.of(
        PlayerView(
          seat: state.turn,
          hand: first,
          discardPile: [up],
          stockCount: stock.length,
          history: const [],
          scores: state.scores,
          phase: Phase.upcard,
          handNo: state.handNo,
          takenThisTurn: null,
        ),
      );
      final hand = FastHand.of(
        seen,
        const [],
        opponent: cardsToBits(second),
        stock: [for (final card in stock) cardToBit(card)],
        forNetwork: true,
      );
      return _playOut(hand, view);
    }

    final stock = [...state.stock];
    var real = 0;
    for (var i = 0; i < _cardPlayouts; i++) {
      real += chance(
        state.hands[state.turn],
        state.hands[1 - state.turn],
        state.discardPile.single,
        stock..shuffle(random),
      );
    }
    final deck = fullDeck();
    var average = 0;
    for (var i = 0; i < _newDeals; i++) {
      deck.shuffle(random);
      average += chance(
        deck.sublist(0, 10),
        deck.sublist(10, 20),
        deck[20],
        deck.sublist(21),
      );
    }
    return (real / _cardPlayouts - average / _newDeals) / WinChances.certain;
  }
}

/// A finished hand and the work its review takes.
final class HandToReview {
  HandToReview._({
    required this.tasks,
    required this.before,
    required this.after,
  });

  /// Hand [handNo] (from 1) of a game, for the player at [seat]. Throws an
  /// [ArgumentError] if the actions do not replay or that hand is not over.
  factory HandToReview.fromGame(
    int seed,
    List<String> actions, {
    required int handNo,
    required int seat,
  }) {
    var now = newGame(seed);
    GameState? dealt = handNo == 1 ? now : null;
    final moves = <Action>[];
    for (final id in actions) {
      if (now.phase == Phase.handOver) {
        now = nextHand(now);
        if (now.handNo == handNo) dealt = now;
      }
      final Action action;
      try {
        action = actionFromId(id);
      } on FormatException {
        throw ArgumentError.value(id, 'actions', 'not an action');
      }
      now = apply(now, action);
      if (now.handNo == handNo) moves.add(action);
    }
    if (dealt == null) {
      throw ArgumentError.value(handNo, 'handNo', 'the game has no such hand');
    }
    return HandToReview.of(dealt, moves, seat: seat);
  }

  /// The hand just [dealt], after all [moves] of it, for the player at [seat].
  /// Throws an [ArgumentError] if a move is not legal or the hand is not over.
  factory HandToReview.of(
    GameState dealt,
    List<Action> moves, {
    required int seat,
  }) {
    if (seat != 0 && seat != 1) {
      throw ArgumentError.value(seat, 'seat', 'not 0 or 1');
    }
    // By the place of a move, so that both players' reviews measure a card
    // with the same random numbers.
    var next = (dealt.seed * 1009 + dealt.handNo) * 10007;
    final tasks = <ReviewTask>[DealtCards(dealt, seat: seat, seed: next++)];
    var now = dealt;
    for (final (i, action) in moves.indexed) {
      final (first, second, card) = (next++, next++, next++);
      final after = apply(now, action);
      final legal = legalActions(now);
      if (now.turn == seat &&
          legal.length > 1 &&
          action is! Gin &&
          action is! BigGin) {
        tasks.add(
          JudgedMove(
            view: viewFor(now, seat),
            legal: legal,
            played: action,
            move: i,
            seed: first,
            secondSeed: second,
          ),
        );
      }
      if (action is DrawStock) {
        tasks.add(DrawnCard(now, seat: seat, seed: card));
      }
      now = after;
    }
    if (!now.isHandOver) {
      throw ArgumentError.value(dealt.handNo, 'handNo', 'the hand is not over');
    }
    double chance(GameState s, int dealer) =>
        WinChances.neural.steps(
          mine: s.scores[seat],
          theirs: s.scores[1 - seat],
          dealing: seat == dealer,
        ) /
        WinChances.certain;
    return HandToReview._(
      tasks: List.unmodifiable(tasks),
      before: chance(dealt, dealt.dealer),
      after: chance(now, 1 - dealt.dealer),
    );
  }

  final List<ReviewTask> tasks;

  /// The chance to win the game before the deal, and after the hand.
  final double before;
  final double after;
}

/// How much the cards and the player's own moves changed its chance to win the
/// game in one hand. Chances are 0 to 1.
final class HandReview {
  HandReview._({
    required this.before,
    required this.after,
    required this.cards,
    required List<CostlyMove> costly,
  }) : costly = List.unmodifiable(costly);

  /// [answers] in the order of [HandToReview.tasks].
  factory HandReview.of(HandToReview hand, List<ReviewAnswer> answers) {
    if (answers.length != hand.tasks.length) {
      throw ArgumentError.value(
        answers.length,
        'answers',
        'not one for each of the ${hand.tasks.length} tasks',
      );
    }
    return HandReview._(
      before: hand.before,
      after: hand.after,
      cards: answers.fold(0, (sum, a) => sum + a.luck),
      costly: [for (final a in answers) ?a.costly]
        ..sort((a, b) {
          final byCost = b._cost.compareTo(a._cost);
          return byCost != 0 ? byCost : a.move.compareTo(b.move);
        }),
    );
  }

  /// Throws a [FormatException] for anything but a review of this version.
  factory HandReview.fromJson(Map<String, Object?> json) {
    if (json
        case {
          'version': handReviewVersion,
          'before': final num before,
          'after': final num after,
          'cards': final num cards,
          'costly': final List<Object?> costly,
        }
        when _isChance(before) && _isChance(after)) {
      return HandReview._(
        before: before.toDouble(),
        after: after.toDouble(),
        cards: cards.toDouble(),
        costly: [for (final move in costly) _costlyFromJson(move)],
      );
    }
    throw const FormatException('Not a hand review of this version');
  }

  static CostlyMove _costlyFromJson(Object? json) {
    if (json
        case {
          'move': final int move,
          'played': final String played,
          'better': final String better,
          'chancePlayed': final num chancePlayed,
          'chanceBetter': final num chanceBetter,
        }
        when move >= 0 && _isChance(chancePlayed) && _isChance(chanceBetter)) {
      return (
        move: move,
        played: actionFromId(played),
        better: actionFromId(better),
        chancePlayed: chancePlayed.toDouble(),
        chanceBetter: chanceBetter.toDouble(),
      );
    }
    throw const FormatException('Not a costly move');
  }

  static bool _isChance(num value) => value >= 0 && value <= 1;

  Map<String, Object?> toJson() => {
    'version': handReviewVersion,
    'before': before,
    'after': after,
    'cards': cards,
    'costly': [
      for (final c in costly)
        {
          'move': c.move,
          'played': c.played.id,
          'better': c.better.id,
          'chancePlayed': c.chancePlayed,
          'chanceBetter': c.chanceBetter,
        },
    ],
  };

  /// The chance to win the game before the deal.
  final double before;

  /// The chance after the hand; 1 or 0 if it ended the game.
  final double after;

  /// The luck of the deal and of both players' draws.
  final double cards;

  /// The costly moves, the dearest first.
  final List<CostlyMove> costly;

  /// Minus the sum of what the [costly] moves cost, so 0 or less.
  double get moves => costly.fold(0, (sum, c) => sum - c._cost);

  /// What neither the cards nor the moves explain: the opponent's play and
  /// the inaccuracy of the estimates.
  double get rest => after - before - cards - moves;
}

extension on CostlyMove {
  double get _cost => chanceBetter - chancePlayed;
}

extension on List<int> {
  int get sum => fold(0, (a, b) => a + b);
}
