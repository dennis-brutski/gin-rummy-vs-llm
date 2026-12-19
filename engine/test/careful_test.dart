import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/careful_rules.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:test/test.dart';

List<Card> h(String s) => Card.parseAll(s);
Card c(String s) => Card.parse(s);
int bits(String cards) => cardsToBits(h(cards));

typedef Move = ({int seat, Action action});

Move me(Action a) => (seat: 0, action: a);
Move opponent(Action a) => (seat: 1, action: a);

/// Seat 0 to throw a card from the 11 cards of [hand].
PlayerView throwing(
  String hand, {
  String pile = '',
  List<Move> history = const [],
  Card? taken,
}) => PlayerView(
  seat: 0,
  hand: h(hand),
  discardPile: h(pile),
  stockCount: 20,
  history: history,
  scores: const [0, 0],
  phase: Phase.discard,
  handNo: 1,
  takenThisTurn: taken,
);

Future<Action> play(PlayerView view, {bool readsOpponent = true}) async {
  final legal = <Action>[
    if (bestMelds(view.hand).deadwoodPoints == 0) const BigGin(),
    for (final card in view.hand)
      if (card != view.takenThisTurn) ...[
        Discard(card),
        ...switch (bestMelds(view.hand.where((x) => x != card))
            .deadwoodPoints) {
          0 => [Gin(card)],
          <= 10 => [Knock(card)],
          _ => const [],
        },
      ],
  ];
  final player = CarefulPlayer(readsOpponent: readsOpponent);
  return (await player.decide(view, legal)).action;
}

/// The opponent took the upcard Q♥ and threw [thrown]; seat 0 has drawn.
List<Move> tookQueenAndThrew(String thrown) => [
  me(const PassUpcard()),
  opponent(TakeUpcard(c('Q♥'))),
  opponent(Discard(c(thrown))),
  me(const DrawStock()),
];

void main() {
  group('knocking', () {
    // Without the K♠ the deadwood is A♣ 3♦ 6♠, which no card makes gin.
    const ten = '10♥ J♥ Q♥ K♥ 8♠ 8♦ 8♣ A♣ 3♦ 6♠ K♠';
    // Without the K♠ the deadwood is A♣ 4♠, which no card makes gin.
    const five = '10♥ J♥ Q♥ K♥ 8♠ 8♦ 8♣ 8♥ A♣ 4♠ K♠';

    CarefulMove move(String hand, int thrown, {String pile = ''}) =>
        carefulThrow(hand: bits(hand), pile: bits(pile), thrown: thrown).move;

    test('with deadwood 10: up to 9 cards thrown', () {
      expect(move(ten, 9), CarefulMove.knock);
      expect(move(ten, 10), CarefulMove.discard);
    });

    test('with deadwood 5: up to 19 cards thrown', () {
      expect(move(five, 19), CarefulMove.knock);
      expect(move(five, 20), CarefulMove.discard);
    });

    test('not with four cards that give gin, but with three', () {
      // Without the Q♠, the cards K♦, 4♥, 8♦ and Q♦ give gin.
      const hand = 'K♠ K♥ K♣ A♥ 2♥ 3♥ 9♦ 10♦ J♦ 5♣ Q♠';
      expect(move(hand, 3), CarefulMove.discard);
      expect(move(hand, 3, pile: '4♥'), CarefulMove.knock);
    });

    test('throws the card that leaves the least deadwood', () {
      final choice = carefulThrow(hand: bits(ten), pile: 0, thrown: 0);
      expect(choice, (move: CarefulMove.knock, card: bits('K♠')));
    });

    test('not by throwing the card just taken', () {
      final choice = carefulThrow(
        hand: bits(ten),
        pile: 0,
        thrown: 0,
        taken: bits('K♠'),
      );
      expect(choice.move, CarefulMove.discard);
      expect(choice.card, isNot(bits('K♠')));
    });

    test('the player counts the cards both have thrown', () async {
      // Each round both throw a card: 2 per round, 4 moves.
      List<Move> rounds(int n) => [
        for (var i = 0; i < n; i++) ...[
          me(const DrawStock()),
          me(Discard(c('2♦'))),
          opponent(const DrawStock()),
          opponent(Discard(c('5♦'))),
        ],
        me(const DrawStock()),
      ];
      expect(
        await play(throwing(ten, pile: '2♦ 5♦', history: rounds(4))),
        Knock(c('K♠')),
      );
      expect(
        await play(throwing(ten, pile: '2♦ 5♦', history: rounds(5))),
        isA<Discard>(),
      );
    });
  });

  group('discarding', () {
    /// The card thrown from [hand], which is too high to knock with.
    String thrownFrom(
      String hand, {
      required int thrown,
      String pile = '',
      String opponentThrew = '',
    }) {
      final choice = carefulThrow(
        hand: bits(hand),
        pile: bits(pile),
        thrown: thrown,
        opponentThrew: bits(opponentThrew),
      );
      expect(choice.move, CarefulMove.discard);
      return bitsToCards(choice.card).single.toString();
    }

    test('low deadwood counts more, completing cards less, with time', () {
      // Throwing the 9♦ leaves deadwood 38 and 6 completing cards, the 10♠
      // 37 and 5. So the 9♦ is ahead by 2.6 − 0.4·t: up to t = 6. Without the
      // D·t term, or with a fixed weight for H, it would stay ahead at 7.
      const hand = '7♣ 9♦ A♥ 7♥ J♥ Q♥ K♥ A♠ 4♠ 8♠ 10♠';
      expect(thrownFrom(hand, thrown: 2), '9♦');
      expect(thrownFrom(hand, thrown: 6), '9♦');
      expect(thrownFrom(hand, thrown: 7), '10♠');
      expect(thrownFrom(hand, thrown: 12), '10♠');
    });

    test('completing cards count for nothing from 15 cards thrown on', () {
      // Throwing the 10♠, J♠ or K♠ leaves deadwood 33 each, and 9, 6 or 8
      // completing cards. Once those do not count, the highest rank goes; if
      // they counted against a card, the J♠ would.
      const hand = '5♦ J♦ Q♦ K♦ A♥ 4♥ A♠ 2♠ 10♠ J♠ K♠';
      expect(thrownFrom(hand, thrown: 14), '10♠');
      expect(thrownFrom(hand, thrown: 15), 'K♠');
      expect(thrownFrom(hand, thrown: 20), 'K♠');
    });

    test('completing cards in the discard pile do not count', () {
      // 7♦ 8♦ wait for the 6♦ and 9♦. With both gone, J♠ Q♠ are worth more.
      const hand = 'Q♣ 2♦ 7♦ 8♦ Q♦ 4♥ Q♥ A♠ 5♠ J♠ Q♠';
      expect(thrownFrom(hand, thrown: 2), 'J♠');
      expect(thrownFrom(hand, thrown: 2, pile: '6♦ 9♦'), '8♦');
    });

    test('a card the opponent threw makes a like card go first', () {
      // Throwing the J♠ or the 10♦ leaves deadwood 32 and 8 completing cards.
      const hand = '2♣ 4♣ A♦ 2♦ 10♦ 6♥ 7♥ 8♥ 5♠ 8♠ J♠';
      expect(thrownFrom(hand, thrown: 2, pile: '10♣'), 'J♠');
      expect(
        thrownFrom(hand, thrown: 2, pile: '10♣', opponentThrew: '10♣'),
        '10♦',
      );
    });
  });

  test('takes gin', () async {
    expect(
      await play(throwing('A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 10♦ J♦ Q♦ 8♣')),
      Gin(c('8♣')),
    );
  });

  test('of several gins takes the one with the higher discard', () async {
    // Three runs leave the 5♣, three sets the 8♠; no way melds all eleven.
    const hand = '5♣ 5♠ 6♠ 7♠ 8♠ 5♥ 6♥ 7♥ 5♦ 6♦ 7♦';
    expect(await play(throwing(hand)), Gin(c('8♠')));
    expect(await play(throwing(hand, taken: c('8♠'))), Gin(c('5♣')));
  });

  test('takes big gin', () async {
    const hand = 'A♥ 2♥ 3♥ 6♠ 6♦ 6♣ 9♦ 10♦ J♦ Q♦ K♦';
    expect(await play(throwing(hand)), const BigGin());
  });

  test(
    'with equal deadwood keeps the cards with more completing cards',
    () async {
      // The tie rule alone would throw a king.
      const hand = 'K♥ K♦ J♠ 8♣ 7♥ 6♦ 5♣ 4♥ 2♠ A♦ 3♣';
      expect(await play(throwing(hand)), Discard(c('J♠')));
      expect(
        (await GreedyPlayer().decide(throwing(hand), [
          for (final card in h(hand)) Discard(card),
        ])).action,
        Discard(c('K♥')),
      );
    },
  );

  group('taking the face-up card', () {
    // Deadwood 22. The 8♣ fits nothing, but could replace the K♦.
    const fives = '5♣ 5♥ 5♠ 10♦ 10♥ 10♠ 3♣ 6♦ K♦ 6♠';

    /// What [player] does when [card] lies face up beside [hand].
    Action answer(
      Player Function() player,
      String hand,
      String card, {
      bool upcard = false,
    }) {
      final view = PlayerView(
        seat: 0,
        hand: h(hand),
        discardPile: [c(card)],
        stockCount: 20,
        history: const [],
        scores: const [0, 0],
        phase: upcard ? Phase.upcard : Phase.draw,
        handNo: 1,
        takenThisTurn: null,
      );
      final legal = upcard
          ? [TakeUpcard(c(card)), const PassUpcard()]
          : [const DrawStock(), TakeDiscard(c(card))];
      return switch (player()) {
        final CarefulPlayer p => p.decideNow(view, legal).action,
        final GreedyPlayer p => p.decideNow(view, legal).action,
        final p => throw ArgumentError.value(p),
      };
    }

    /// Checks that Careful, reading or not, takes [card] or leaves it, both
    /// from the discard pile and as the upcard.
    void expectTakes(String hand, String card, bool takes) {
      for (final reads in [true, false]) {
        CarefulPlayer careful() => CarefulPlayer(readsOpponent: reads);
        expect(
          answer(careful, hand, card),
          takes ? TakeDiscard(c(card)) : const DrawStock(),
        );
        expect(
          answer(careful, hand, card, upcard: true),
          takes ? TakeUpcard(c(card)) : const PassUpcard(),
        );
      }
    }

    test('not one that only replaces a higher card; Greedy does', () {
      const run = '5♣ 8♣ 4♦ 7♦ 8♦ 10♦ 5♥ 6♥ A♠ 6♠';
      for (final (hand, card) in [(fives, '8♣'), (run, '9♥')]) {
        expectTakes(hand, card, false);
        expect(answer(GreedyPlayer.new, hand, card), TakeDiscard(c(card)));
        expect(
          answer(GreedyPlayer.new, hand, card, upcard: true),
          TakeUpcard(c(card)),
        );
      }
    });

    test('one that makes a new set', () => expectTakes(fives, '6♥', true));

    test('one that makes a new run', () {
      expectTakes('5♣ 5♥ 5♠ 10♦ 10♥ 10♠ 3♣ 6♦ K♦ 7♦', '8♦', true);
    });

    test('one that extends a set or a run', () {
      expectTakes(fives, '10♣', true);
      expectTakes('5♣ 6♣ 7♣ 10♦ 10♥ 10♠ 3♣ 6♦ K♦ 2♠', '8♣', true);
    });

    test('not one that joins a meld without lowering the deadwood', () {
      // The 5♣ makes a set only by breaking both runs.
      expectTakes('5♥ 6♥ 7♥ 5♠ 6♠ 7♠ A♦ 2♣ A♣ 4♦', '5♣', false);
    });

    test('exactly when it joins a meld and lowers the deadwood', () async {
      final counts = <({bool joins, bool lowers}), int>{};
      for (var seed = 0; seed < 20; seed++) {
        final positions = <(PlayerView, List<Action>)>[];
        await playGame(
          [GreedyPlayer(), RandomPlayer(seed)],
          seed,
          onDecision: (s, seat, legal, _) {
            if (legal.any((a) => a is TakeUpcard || a is TakeDiscard)) {
              positions.add((viewFor(s, seat), legal));
            }
          },
        );
        for (final (view, legal) in positions.take(20)) {
          final hand = view.hand;
          final card = view.discardPile.last;
          final joins = [
            for (final (i, a) in hand.indexed)
              for (final b in hand.skip(i + 1)) isMeld([a, b, card]),
          ].contains(true);
          final deadwood = bestMelds(hand).deadwoodPoints;
          final lowers = hand.any(
            (thrown) =>
                bestMelds([
                  card,
                  for (final x in hand)
                    if (x != thrown) x,
                ]).deadwoodPoints <
                deadwood,
          );
          final action = CarefulPlayer().decideNow(view, legal).action;
          expect(
            action is TakeUpcard || action is TakeDiscard,
            joins && lowers,
            reason: 'seed $seed, $hand, $card',
          );
          final kind = (joins: joins, lowers: lowers);
          counts[kind] = (counts[kind] ?? 0) + 1;
        }
      }
      expect(counts.values.fold(0, (a, b) => a + b), greaterThanOrEqualTo(200));
      expect(counts[(joins: true, lowers: true)], greaterThan(10));
      expect(counts[(joins: false, lowers: true)], greaterThan(10));
      expect(counts[(joins: false, lowers: false)], greaterThan(10));
    });
  });

  group('reading the opponent', () {
    int danger(String card, {required String seen}) => dangerOf(
      bits(card),
      opponentHas: bits('Q♥'),
      unseen: ~bits('$card $seen'),
    );

    test('danger: a queen taken after J♥ was thrown is for queens', () {
      expect(danger('Q♠', seen: 'J♥'), 1);
      expect(danger('K♥', seen: 'J♥'), 0);
      expect(danger('10♥', seen: 'J♥'), 0);
    });

    test('danger: with J♥ unseen the queen may be for a run too', () {
      expect(danger('Q♠', seen: '2♣'), 1);
      expect(danger('K♥', seen: '2♣'), 1);
      expect(danger('10♥', seen: '2♣'), 1);
    });

    test('danger: none from queens once no third queen is unseen', () {
      expect(danger('Q♠', seen: 'Q♦ Q♣'), 0);
    });

    test('danger counts each known card once', () {
      expect(
        dangerOf(
          bits('Q♠'),
          opponentHas: bits('Q♥ K♠ 2♣'),
          unseen: ~bits('Q♠'),
        ),
        2,
      );
    });

    test('danger: runs stay within their suit', () {
      expect(
        dangerOf(bits('A♦'), opponentHas: bits('K♣'), unseen: ~bits('A♦')),
        0,
      );
    });

    test('safe: same rank 2, direct neighbour 1', () {
      final threw = bits('J♥');
      expect(safetyOf(bits('J♠'), opponentThrew: threw), 2);
      expect(safetyOf(bits('10♥'), opponentThrew: threw), 1);
      expect(safetyOf(bits('Q♥'), opponentThrew: threw), 1);
      expect(safetyOf(bits('9♥'), opponentThrew: threw), 0);
      expect(safetyOf(bits('10♠'), opponentThrew: threw), 0);
      expect(safetyOf(bits('J♠'), opponentThrew: bits('J♥ 10♠')), 3);
      expect(safetyOf(bits('A♦'), opponentThrew: bits('K♣')), 0);
    });

    test('changes the card thrown', () async {
      // Q♠ and J♦ are alike but for rank; the opponent has Q♥.
      const hand = 'Q♠ J♦ 9♣ 8♥ 7♦ 6♠ 5♥ 4♦ 3♣ 2♠ A♥';
      final view = throwing(hand, pile: '2♣', history: tookQueenAndThrew('2♣'));
      expect(await play(view, readsOpponent: false), Discard(c('Q♠')));
      expect(await play(view), Discard(c('J♦')));
    });
  });

  group('knownOpponentCards', () {
    Set<Card> known(List<Move> history) =>
        knownOpponentCards(throwing('A♠', history: history));

    test('the upcard the opponent took', () {
      expect(known(tookQueenAndThrew('J♥')), {c('Q♥')});
    });

    test('a card taken from the discard pile', () {
      expect(
        known([
          me(Discard(c('7♦'))),
          opponent(TakeDiscard(c('7♦'))),
          opponent(Discard(c('K♠'))),
        ]),
        {c('7♦')},
      );
    });

    test('not a card discarded again', () {
      expect(
        known([
          opponent(TakeDiscard(c('7♦'))),
          opponent(Discard(c('K♠'))),
          me(const DrawStock()),
          me(Discard(c('2♠'))),
          opponent(const DrawStock()),
          opponent(Discard(c('7♦'))),
        ]),
        isEmpty,
      );
    });

    test("not the player's own takes", () {
      expect(
        known([
          me(TakeUpcard(c('Q♥'))),
          me(Discard(c('2♠'))),
          opponent(const DrawStock()),
          opponent(Discard(c('3♠'))),
          me(TakeDiscard(c('3♠'))),
        ]),
        isEmpty,
      );
    });
  });

  group('options', () {
    // Throwing the K♠ leaves A♣ 2♦ 4♠: 7 deadwood, which no card makes gin.
    // With 17 cards thrown the formula does not knock with that.
    const seven = '10♥ J♥ Q♥ K♥ 8♠ 8♦ 8♣ A♣ 2♦ 4♠ K♠';

    /// Seat 0 to throw from [hand] at these game [scores], after 17 cards
    /// thrown.
    PlayerView late(String hand, List<int> scores) => PlayerView(
      seat: 0,
      hand: h(hand),
      discardPile: h('2♣ 3♣ 4♣ 5♣ 6♣ 7♣ 9♣ 10♣ J♣'),
      stockCount: 10,
      history: [
        for (final card in h(
          '2♥ 3♥ 4♥ 5♥ 6♥ 7♥ 9♥ 2♠ 3♠ 5♠ 6♠ 7♠ 9♠ 10♠ '
          'J♠ Q♠ 3♦',
        ))
          (seat: 1, action: Discard(card)),
      ],
      scores: scores,
      phase: Phase.discard,
      handNo: 3,
      takenThisTurn: null,
    );

    Future<Action> playWith(CarefulOptions options, PlayerView view) async {
      final legal = <Action>[
        for (final card in view.hand) ...[
          Discard(card),
          if (bestMelds(view.hand.where((x) => x != card)).deadwoodPoints
              case final d when d <= 10)
            d == 0 ? Gin(card) : Knock(card),
        ],
      ];
      return (await CarefulPlayer(
        readsOpponent: false,
        options: options,
      ).decide(view, legal)).action;
    }

    test('the formula alone does not knock with 7 after 17 thrown', () {
      expect(
        carefulThrow(hand: bits(seven), pile: 0, thrown: 17).move,
        CarefulMove.discard,
      );
    });

    test('end80 knocks with 7 once either score is 80 or more', () async {
      const end80 = CarefulOptions(endKnockAt: 80);
      expect(await playWith(end80, late(seven, [80, 0])), Knock(c('K♠')));
      expect(await playWith(end80, late(seven, [12, 95])), Knock(c('K♠')));
      expect(await playWith(end80, late(seven, [79, 79])), isA<Discard>());
      expect(
        await playWith(const CarefulOptions(), late(seven, [90, 90])),
        isA<Discard>(),
      );
    });

    test('end80 knocks only with 10 or less', () {
      // Throwing the K♠ leaves A♣ 3♦ 7♠: 11 deadwood.
      final choice = carefulThrow(
        hand: bits('10♥ J♥ Q♥ K♥ 8♠ 8♦ 8♣ A♣ 3♦ 7♠ K♠'),
        pile: 0,
        thrown: 17,
        options: const CarefulOptions(endKnockAt: 80),
        highestScore: 99,
      );
      expect(choice.move, CarefulMove.discard);
    });

    test('end80 still goes gin', () async {
      const gin = 'A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 10♦ J♦ Q♦ 8♣';
      expect(
        await playWith(
          const CarefulOptions(endKnockAt: 80),
          late(gin, [90, 0]),
        ),
        Gin(c('8♣')),
      );
    });

    test('points saved: what each completing card lowers the deadwood', () {
      // No melds, 68 deadwood. The 6♥ and the 9♥ each make a run with
      // 7♥ 8♥, and the K♠ goes: 43 deadwood, 25 saved. The 4♦ makes one
      // with 3♦ 5♦: 50 deadwood, 18 saved.
      final kept = bits('7♥ 8♥ K♠ Q♣ J♦ 2♠ 3♦ 4♣ 9♠ 5♦');
      expect(pointsSaved(kept, ~kept), 25 + 25 + 18);
      expect(pointsSaved(kept, ~(kept | bits('9♥'))), 25 + 18);
      expect(pointsSaved(kept, ~(kept | bits('4♦ 6♥ 9♥'))), 0);
    });

    /// Discard positions of seat 0 in seeded games of Careful and Greedy.
    Future<List<PlayerView>> throwViews(int count) async {
      final views = <PlayerView>[];
      for (var seed = 0; views.length < count; seed++) {
        await playGame(
          [CarefulPlayer(), GreedyPlayer()],
          seed,
          onDecision: (s, seat, legal, _) {
            if (seat == 0 &&
                legal.any((a) => a is Discard) &&
                views.length < count) {
              views.add(viewFor(s, 0));
            }
          },
        );
      }
      return views;
    }

    ({CarefulMove move, int card}) choiceAt(PlayerView view, int weight) =>
        carefulThrow(
          hand: cardsToBits(view.hand),
          pile: cardsToBits(view.discardPile),
          thrown: view.history.where((m) => m.action is Discard).length,
          taken: view.takenThisTurn == null
              ? 0
              : cardsToBits([view.takenThisTurn!]),
          options: CarefulOptions(savedWeight: weight),
        );

    test('saved weight 0 throws as today on 200 positions', () async {
      for (final view in await throwViews(200)) {
        final today = carefulThrow(
          hand: cardsToBits(view.hand),
          pile: cardsToBits(view.discardPile),
          thrown: view.history.where((m) => m.action is Discard).length,
          taken: view.takenThisTurn == null
              ? 0
              : cardsToBits([view.takenThisTurn!]),
        );
        expect(choiceAt(view, 0), today);
      }
    });

    test('saved8 changes the card thrown in some position', () async {
      final views = await throwViews(200);
      expect(views.where((v) => choiceAt(v, 8) != choiceAt(v, 0)), isNotEmpty);
    });

    test('the name and the meta show the options', () async {
      expect(CarefulPlayer().name, 'careful');
      const both = CarefulOptions(endKnockAt: 80, savedWeight: 8);
      final player = CarefulPlayer(options: both);
      expect(player.name, 'careful+end80+saved8');
      final view = late(seven, [0, 0]);
      final d = player.decideNow(view, [
        for (final card in view.hand) Discard(card),
      ]);
      expect(d.meta['options'], 'end80+saved8');
      final plain = CarefulPlayer().decideNow(view, [
        for (final card in view.hand) Discard(card),
      ]);
      expect(plain.meta, isEmpty);
    });
  });

  test('wins at least 55% of 200 games against greedy', () async {
    var wins = 0;
    for (var seed = 0; seed < 200; seed++) {
      final r = await playGame(
        seed.isEven
            ? [CarefulPlayer(), GreedyPlayer()]
            : [GreedyPlayer(), CarefulPlayer()],
        seed,
      );
      if (r.winner == (seed.isEven ? 0 : 1)) wins++;
    }
    expect(wins, greaterThanOrEqualTo(110));
  });
}
