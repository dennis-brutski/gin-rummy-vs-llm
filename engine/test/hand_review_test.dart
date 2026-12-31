import 'dart:convert';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/hand_review.dart';
import 'package:gin_engine/src/win_chances.dart';
import 'package:test/test.dart';

import 'look_ahead/nets.dart';

final _net = quickNet();
final _dealing = randomNet(dealInputs, dealOutputs, 5);
final _playouts = ReviewPlayouts(net: _net, dealing: _dealing);
final _player = NetPlayer.withWeights(_net);

List<Card> cards(String text) => Card.parseAll(text);

/// A hand just dealt by seat 1, with [top] the first cards to be drawn. The
/// other cards of the stock are in deck order.
GameState dealt(
  String mine,
  String theirs, {
  required String upcard,
  required String top,
  List<int> scores = const [0, 0],
}) {
  final hands = [cards(mine), cards(theirs)];
  final first = cards(top);
  final used = {...hands[0], ...hands[1], Card.parse(upcard), ...first};
  return GameState.debug(
    seed: 1,
    handNo: 1,
    dealer: 1,
    turn: 0,
    phase: Phase.upcard,
    hands: hands,
    stock: [
      for (final card in fullDeck())
        if (!used.contains(card)) card,
      ...first.reversed,
    ],
    discardPile: [Card.parse(upcard)],
    scores: scores,
    handsWon: const [0, 0],
    history: const [],
    takenThisTurn: null,
    lastHand: null,
    finalScores: null,
  );
}

/// [first] and then the network's moves until the hand from [s] is over.
List<Action> playedOn(GameState s, List<Action> first) {
  final actions = [...first];
  var now = first.fold(s, apply);
  while (!now.isHandOver) {
    final action = _player
        .decideNow(viewFor(now, now.turn), legalActions(now))
        .action;
    actions.add(action);
    now = apply(now, action);
  }
  return actions;
}

/// The network's game against itself.
({List<String> actions, GameState end, List<int> movesByHand}) netGame(
  int seed,
) {
  var s = newGame(seed);
  final actions = <String>[];
  final movesByHand = <int>[];
  while (true) {
    final hand = playedOn(s, const []);
    actions.addAll(hand.map((a) => a.id));
    movesByHand.add(hand.length);
    s = hand.fold(s, apply);
    if (s.phase == Phase.gameOver) {
      return (actions: actions, end: s, movesByHand: movesByHand);
    }
    s = nextHand(s);
  }
}

/// Answers that found nothing.
List<ReviewAnswer> nothing(HandToReview hand) => [
  for (final _ in hand.tasks) (costly: null, luck: 0),
];

/// The review of [hand], worked out on several isolates to be quick.
Future<HandReview> review(HandToReview hand) async {
  final workers = Workers(4, _playouts.answer);
  try {
    return HandReview.of(hand, await workers.answers(hand.tasks));
  } finally {
    await workers.stop();
  }
}

/// What was found about each judged move of [hand], by its place in it.
Map<int, CostlyMove?> verdicts(HandToReview hand) => {
  for (final task in hand.tasks.whereType<JudgedMove>())
    task.move: _playouts.answer(task).costly,
};

/// Seat 0 draws K♥ and may then knock with 9 deadwood; seat 1 has nothing.
GameState _knockAt95() => dealt(
  '3♣ 4♣ 5♣ 6♣ 10♠ J♠ Q♠ K♠ A♦ 8♥',
  'A♥ 3♥ 5♥ 7♦ 9♦ J♦ Q♣ 9♣ 7♠ 5♠',
  upcard: 'K♦',
  top: 'K♥ Q♥ 2♦',
  scores: const [95, 0],
);
const _toFirstDraw = [PassUpcard(), PassUpcard(), DrawStock()];

void main() {
  test('a knock that surely wins the game is better than going on', () async {
    final s = _knockAt95();
    final actions = playedOn(s, [..._toFirstDraw, Discard(Card.parse('5♣'))]);
    final found = await review(HandToReview.of(s, actions, seat: 0));
    final costly = found.costly.single;
    expect(costly.move, 3);
    expect(costly.played, Discard(Card.parse('5♣')));
    expect(costly.better, isA<Knock>());
    expect(costly.chanceBetter, greaterThan(costly.chancePlayed + .02));
  });

  test('a knock with chosen melds is the same move as the plain knock', () {
    final s = _knockAt95();
    final knock = Knock(
      Card.parse('K♥'),
      melds: [cards('3♣ 4♣ 5♣ 6♣'), cards('10♠ J♠ Q♠ K♠')],
    );
    final hand = HandToReview.of(s, [..._toFirstDraw, knock], seat: 0);
    final judged = verdicts(hand);
    expect(judged, contains(3));
    expect(judged[3], isNull);
  });

  test('a gin that was made is not judged, a gin passed up is', () {
    // K♥ drawn: gin by throwing it. The deal is worth nothing to seat 1.
    final s = dealt(
      '3♣ 4♣ 5♣ 6♣ 10♠ J♠ Q♠ A♦ A♥ A♠',
      '3♥ 5♥ 7♦ 9♦ J♦ Q♣ 9♣ 7♠ 5♠ 2♥',
      upcard: 'K♦',
      top: 'K♥ Q♥ 2♦',
    );
    final king = Card.parse('K♥');
    final made = HandToReview.of(s, [..._toFirstDraw, Gin(king)], seat: 0);
    expect(made.tasks.whereType<JudgedMove>().map((t) => t.move), [0]);

    final passedUp = HandToReview.of(
      s,
      playedOn(s, [..._toFirstDraw, Discard(Card.parse('A♠'))]),
      seat: 0,
    );
    final task = passedUp.tasks.whereType<JudgedMove>().firstWhere(
      (t) => t.move == 3,
    );
    expect(_playouts.answer(task).costly?.better, Gin(king));
  });

  test('big gin counts as gin', () {
    // K♠ drawn: all 11 cards are melded.
    final melded = dealt(
      '3♣ 4♣ 5♣ 6♣ 10♠ J♠ Q♠ A♦ A♥ A♠',
      '3♥ 5♥ 7♦ 9♦ J♦ Q♣ 9♣ 7♠ 5♠ 2♥',
      upcard: 'K♦',
      top: 'K♠ Q♥ 2♦',
    );
    final before = _toFirstDraw.fold(melded, apply);
    expect(legalActions(before), contains(const BigGin()));
    final made = HandToReview.of(melded, [
      ..._toFirstDraw,
      const BigGin(),
    ], seat: 0);
    expect(made.tasks.whereType<JudgedMove>().map((t) => t.move), [0]);
    final gin = HandToReview.of(
      melded,
      playedOn(melded, [..._toFirstDraw, Discard(Card.parse('5♣'))]),
      seat: 0,
    );
    final task = gin.tasks.whereType<JudgedMove>().firstWhere(
      (t) => t.move == 3,
    );
    expect(_playouts.answer(task).costly?.better, isA<Gin>());
  });

  test('a verdict does not depend on what the player could not see', () {
    final s = _knockAt95();
    // Three cards of seat 1 change places with cards deep in the stock.
    final other = dealt(
      '3♣ 4♣ 5♣ 6♣ 10♠ J♠ Q♠ K♠ A♦ 8♥',
      'A♥ 3♥ 5♥ 7♦ 9♦ J♦ Q♣ 2♠ 3♠ 4♠',
      upcard: 'K♦',
      top: 'K♥ Q♥ 2♦',
      scores: const [95, 0],
    );
    final actions = [
      ..._toFirstDraw,
      Discard(Card.parse('5♣')),
      const DrawStock(),
      Discard(Card.parse('Q♥')),
      const DrawStock(),
      Discard(Card.parse('8♥')),
    ];
    List<ReviewAnswer> answers(GameState from) => [
      for (final task in HandToReview.of(
        from,
        playedOn(from, actions),
        seat: 0,
      ).tasks.whereType<JudgedMove>())
        if (task.move < actions.length) _playouts.answer(task),
    ];
    final first = answers(s);
    // The upcard and the moves of two turns, the first draw was forced.
    expect(first, hasLength(4));
    expect(first.any((a) => a.costly != null), isTrue);
    expect(answers(other), first);
  });

  group('the luck of a card', () {
    final stock = cards('A♠ 2♦ K♥ Q♥ 8♣ 6♦ 9♠ J♥');

    /// Seat 0, with [mine], to draw from a stock of eight, [last] on top.
    GameState toDraw(String mine, Card last) {
      const theirs = '3♥ 5♥ 7♦ 9♦ J♦ Q♣ 9♣ 7♠ 5♠ 2♥';
      final hands = [cards(mine), cards(theirs)];
      final held = {...hands[0], ...hands[1], ...stock};
      return GameState.debug(
        seed: 1,
        handNo: 1,
        dealer: 1,
        turn: 0,
        phase: Phase.draw,
        hands: hands,
        stock: [
          for (final card in stock)
            if (card != last) card,
          last,
        ],
        discardPile: [
          for (final card in fullDeck())
            if (!held.contains(card)) card,
        ],
        scores: const [10, 20],
        handsWon: const [0, 0],
        history: const [],
        takenThisTurn: null,
        lastHand: null,
        finalScores: null,
      );
    }

    double luck(String mine, Card last) => _playouts
        .answer(
          DrawnCard(toDraw(mine, last), seat: 0, seed: stock.indexOf(last)),
        )
        .luck;

    test('the luck of all cards of a stock adds up to about nothing', () {
      // Too much deadwood to knock at once.
      const mine = '3♣ 4♣ 5♣ 7♣ 10♠ J♠ K♦ A♦ A♥ 8♥';
      final all = [for (final card in stock) luck(mine, card)];
      expect(all.any((l) => l.abs() > .03), isTrue, reason: '$all');
      final sum = all.reduce((a, b) => a + b);
      expect((sum / stock.length).abs(), lessThan(.03));
    });

    test('a card that makes gin is good luck', () {
      const mine = '3♣ 4♣ 5♣ 6♣ 10♠ J♠ Q♠ A♦ A♥ 8♥';
      expect(luck(mine, Card.parse('A♠')), greaterThan(.05));
    });

    test('a deal with gin in sight is good luck', () {
      final s = dealt(
        '3♣ 4♣ 5♣ 6♣ 10♠ J♠ Q♠ A♦ A♥ 8♥',
        '3♥ 5♥ 7♦ 9♦ J♦ Q♣ 9♣ 7♠ 5♠ 2♥',
        upcard: 'A♠',
        top: 'K♥',
      );
      double luck(int seat) =>
          _playouts.answer(DealtCards(s, seat: seat, seed: 1)).luck;
      expect(luck(0), greaterThan(.05));
      expect(luck(1), closeTo(-luck(0), 1e-9));
    });
  });

  group('a hand of a game', () {
    final game = netGame(3);
    HandToReview hand({int handNo = 1, int seat = 0}) =>
        HandToReview.fromGame(3, game.actions, handNo: handNo, seat: seat);
    late final HandReview first;
    setUpAll(() async => first = await review(hand()));

    test('the luck of one player is the bad luck of the other', () async {
      final other = await review(hand(seat: 1));
      expect(first.cards, isNot(0));
      expect(other.cards, closeTo(-first.cards, .03));
      expect(other.before, closeTo(1 - first.before, 1e-9));
      expect(other.after, closeTo(1 - first.after, 1e-9));
    });

    test('has a task for the deal and for each draw of either player', () {
      final moves = game.actions.take(game.movesByHand.first);
      final tasks = hand().tasks;
      expect(tasks.whereType<DealtCards>(), hasLength(1));
      expect(
        tasks.whereType<DrawnCard>(),
        hasLength(moves.where((id) => id == 'draw stock').length),
      );
    });

    test('the chances are those of the scores before and after it', () {
      final states = [newGame(3)];
      for (final id in game.actions.take(game.movesByHand.first)) {
        states.add(apply(states.last, actionFromId(id)));
      }
      final scores = states.last.scores;
      expect(
        first.before,
        WinChances.neural.steps(mine: 0, theirs: 0, dealing: false) /
            WinChances.certain,
      );
      expect(
        first.after,
        WinChances.neural.steps(
              mine: scores[0],
              theirs: scores[1],
              dealing: true,
            ) /
            WinChances.certain,
      );
    });

    test('the same hand gives the same review, also with the tasks answered '
        'in another order', () async {
      final again = hand();
      final tasks = again.tasks;
      final workers = Workers(3, _playouts.answer);
      addTearDown(workers.stop);
      final backwards = await workers.answers(tasks.reversed.toList());
      final second = HandReview.of(again, backwards.reversed.toList());
      expect(second.toJson(), first.toJson());
    });

    test('of a game that is not finished has a review', () async {
      final unfinished = HandToReview.fromGame(
        3,
        // The second hand has just begun.
        game.actions.take(game.movesByHand.first + 1).toList(),
        handNo: 1,
        seat: 0,
      );
      expect((await review(unfinished)).toJson(), first.toJson());
    });

    test('the hand that ends the game ends at 1 or 0', () {
      final winner = game.end.lastHand!.winner!;
      for (final seat in [0, 1]) {
        final last = hand(handNo: game.end.handNo, seat: seat);
        final ended = HandReview.of(last, nothing(last));
        expect(ended.after, seat == winner ? 1 : 0);
        expect(ended.before, inExclusiveRange(0, 1));
      }
    });

    test('an unfinished hand and an illegal move are refused', () {
      void refused(List<String> actions, {int handNo = 1, int seat = 0}) =>
          expect(
            () => HandToReview.fromGame(3, actions, handNo: handNo, seat: seat),
            throwsArgumentError,
          );
      final hand = game.actions.take(game.movesByHand.first).toList();
      refused(hand.sublist(0, hand.length - 1));
      refused(const []);
      refused(['draw stock', ...hand]);
      refused(['no action', ...hand]);
      refused([...hand, 'draw stock']);
      refused([...game.actions, 'pass']);
      refused(hand, handNo: 2);
      refused(hand, handNo: 0);
      refused(hand, seat: 2);
    });

    test('needs an answer for each task', () {
      final one = hand();
      expect(
        () => HandReview.of(one, nothing(one).sublist(1)),
        throwsArgumentError,
      );
    });
  });

  test('a drawn hand has a review', () async {
    // Twenty turns in a row take the discard, throwing what was not taken.
    var s = newGame(4);
    final actions = <Action>[];
    void play(Action action) {
      actions.add(action);
      s = apply(s, action);
    }

    while (!s.isHandOver) {
      final legal = legalActions(s);
      play(
        legal.whereType<TakeUpcard>().firstOrNull ??
            legal.whereType<TakeDiscard>().firstOrNull ??
            legal.whereType<Discard>().first,
      );
    }
    expect(s.lastHand, HandResult.drawn);

    final hand = HandToReview.fromGame(
      4,
      [for (final a in actions) a.id],
      handNo: 1,
      seat: 0,
    );
    final found = await review(hand);
    // The score is the same, but now seat 0 deals.
    expect(found.after, isNot(found.before));
    expect(found.after, closeTo(1 - found.before, 1e-9));
  });

  group('a review', () {
    CostlyMove costs(int move, double cost) => (
      move: move,
      played: Discard(Card.parse('K♥')),
      better: Knock(Card.parse('K♥')),
      chancePlayed: .5 - cost,
      chanceBetter: .5,
    );
    final s = _knockAt95();
    final hand = HandToReview.of(
      s,
      playedOn(s, [..._toFirstDraw, Discard(Card.parse('5♣'))]),
      seat: 0,
    );
    final answers = nothing(hand)
      ..[0] = (costly: null, luck: .125)
      ..[1] = (costly: costs(0, .05), luck: 0)
      ..[2] = (costly: costs(3, .2), luck: 0)
      ..[3] = (costly: null, luck: -.25);
    final found = HandReview.of(hand, answers);

    test('sorts the costly moves, the dearest first', () {
      expect(found.costly, [costs(3, .2), costs(0, .05)]);
      expect(found.moves, closeTo(-.25, 1e-9));
      expect(found.cards, closeTo(-.125, 1e-9));
    });

    test('the parts add up to the whole change', () {
      expect(
        found.before + found.cards + found.moves + found.rest,
        closeTo(found.after, 1e-9),
      );
    });

    test('without costly moves costs nothing', () {
      final none = HandReview.of(hand, nothing(hand));
      expect(none.costly, isEmpty);
      expect(none.moves.isNegative, isFalse);
    });

    test('survives JSON; another version is refused', () {
      Map<String, Object?> json() =>
          jsonDecode(jsonEncode(found.toJson())) as Map<String, Object?>;
      final back = HandReview.fromJson(json());
      expect(back.toJson(), found.toJson());
      expect(back.costly, found.costly);
      expect(back.before, found.before);
      expect(back.after, found.after);
      expect(back.cards, found.cards);

      void refused(Map<String, Object?> json) =>
          expect(() => HandReview.fromJson(json), throwsFormatException);
      refused({});
      refused(json()..['version'] = handReviewVersion + 1);
      refused(json()..remove('after'));
      refused(json()..['cards'] = 'many');
      refused(json()..['before'] = 1.5);
      refused(json()..['costly'] = [1]);
      for (final (field, value) in [
        ('move', -1),
        ('played', 'no action'),
        ('better', null),
        ('chancePlayed', 'low'),
      ]) {
        final damaged = json();
        ((damaged['costly'] as List).first as Map)[field] = value;
        refused(damaged);
      }
    });
  });
}
