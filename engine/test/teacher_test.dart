import 'dart:io';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:test/test.dart';

Card c(String s) => Card.parse(s);

/// Seat [seat] to throw one of 11 cards late in a hand, with the last [stock]
/// cards unseen: the opponent has taken all of its 10 cards from the discard
/// pile. The player has 10 deadwood once it throws the K♠, and Careful no
/// longer knocks with that.
PlayerView late({
  required String opponentHas,
  required String stock,
  int seat = 0,
}) {
  final hand = Card.parseAll('10♥ J♥ Q♥ K♥ 8♠ 8♦ 8♣ A♣ 3♦ 6♠ K♠');
  final has = Card.parseAll(opponentHas);
  final left = Card.parseAll(stock);
  final pile = [
    for (final card in fullDeck())
      if (!hand.contains(card) && !has.contains(card) && !left.contains(card))
        card,
  ];
  return PlayerView(
    seat: seat,
    hand: hand,
    discardPile: pile,
    stockCount: left.length,
    history: [
      for (final card in has) (seat: 1 - seat, action: TakeDiscard(card)),
      for (final card in pile.take(25)) (seat: seat, action: Discard(card)),
    ],
    scores: const [0, 0],
    phase: Phase.discard,
    handNo: 1,
    takenThisTurn: null,
  );
}

List<Action> lateLegal(PlayerView view) => [
  for (final card in view.hand) Discard(card),
  Knock(c('K♠')),
];

Map<String, double> values(Decision d) =>
    d.meta['values']! as Map<String, double>;
Map<String, double> errors(Decision d) =>
    d.meta['std_errors']! as Map<String, double>;

/// Every [every]th decision with a choice in [games] games.
Future<List<(GameState, List<Action>)>> positions(
  int games, {
  int every = 10,
  bool Function(List<Action> legal)? where,
}) async {
  final found = <(GameState, List<Action>)>[];
  for (var seed = 0; seed < games; seed++) {
    var count = 0;
    await playGame(
      [GreedyPlayer(), PatientPlayer()],
      seed,
      onDecision: (s, _, legal, _) {
        if (legal.length < 2 || !(where?.call(legal) ?? true)) return;
        if (count++ % every == 0) found.add((s, legal));
      },
    );
  }
  return found;
}

void main() {
  test('gives every legal action a value', () async {
    final teacher = TeacherPlayer(seed: 1, deals: 5);
    expect(teacher.name, 'teacher');
    final all = await positions(4);
    expect(
      {for (final (s, _) in all) s.phase},
      {Phase.upcard, Phase.draw, Phase.discard},
    );
    for (final (s, legal) in all) {
      final d = await teacher.decide(viewFor(s, s.turn), legal);
      final ids = {for (final a in legal) a.id};
      expect(values(d).keys.toSet(), ids);
      expect(errors(d).keys.toSet(), ids);
      final base = await CarefulPlayer(readsOpponent: false)
          .decide(viewFor(s, s.turn), legal);
      expect(d.meta['base'], base.action.id);
      expect(errors(d)[base.action.id], 0);
      expect(d.meta['deals'], 5);
    }
  });

  group('late in a hand', () {
    // No melds and no lay-offs: 58 deadwood against 10.
    const nothing = '2♣ 4♣ 6♦ 9♦ J♦ 2♥ 5♥ 7♥ 4♠ 9♠';

    for (final seat in [0, 1]) {
      test('values are points for seat $seat', () async {
        final view = late(opponentHas: nothing, stock: '2♠ 3♠', seat: seat);
        final d = await TeacherPlayer(
          seed: 1,
          deals: 4,
        ).decide(view, lateLegal(view));
        // With 2 cards left a discard ends the hand as a draw.
        expect(values(d), {
          for (final card in view.hand) 'discard $card': 0.0,
          'knock, discarding K♠': 48.0,
        });
        expect(d.meta['base'], 'discard K♠');
        expect(d.action, Knock(c('K♠')));
      });
    }

    group('when only the 9♣ gives the opponent gin', () {
      // It has 28 deadwood, so a knock brings 28 - 10. After a discard the
      // 9♣ costs 25 and the player's 10; with another card the hand is drawn.
      final view = late(
        opponentHas: '4♦ 5♦ 6♦ 7♦ 4♣ 5♣ 6♣ 9♦ 9♠ K♦',
        stock: '9♣ 2♥ Q♠',
      );
      const n = 30;
      Future<Decision> play({double margin = 2}) => TeacherPlayer(
        seed: 1,
        deals: n,
        margin: margin,
      ).decide(view, lateLegal(view));

      test('gives the standard error of the difference to the base', () async {
        final d = await play();
        expect(d.meta['base'], 'discard K♠');
        final lost = -values(d)['discard K♠']! * n / 35;
        expect(lost, closeTo(lost.round(), 1e-9));
        expect(lost, inInclusiveRange(1, n - 1));
        expect(values(d)['knock, discarding K♠'], 18);
        // Sample variance of a 35 that comes up `lost` times in n.
        expect(
          errors(d)['knock, discarding K♠'],
          closeTo(35 * sqrt(lost * (n - lost) / (n - 1)) / n, 1e-9),
        );
      });

      test('leaves the base only beyond the margin', () async {
        final d = await play();
        final lead = 18 - values(d)['discard K♠']!;
        final reach = lead / errors(d)['knock, discarding K♠']!;
        expect((await play(margin: reach * 0.99)).action, Knock(c('K♠')));
        expect((await play(margin: reach * 1.01)).action, Discard(c('K♠')));
      });
    });

    group('with the opponent\'s real hand', () {
      // As above, but the opponent's cards are unseen: no takes in history.
      PlayerView unseen() {
        final v = late(opponentHas: nothing, stock: '2♠ 3♠');
        return PlayerView(
          seat: 0,
          hand: v.hand,
          discardPile: v.discardPile,
          stockCount: v.stockCount,
          history: [
            for (final m in v.history)
              if (m.action is! TakeDiscard) m,
          ],
          scores: v.scores,
          phase: v.phase,
          handNo: v.handNo,
          takenThisTurn: null,
        );
      }

      test('plays every deal against it', () async {
        final view = unseen();
        final d = await TeacherPlayer(
          seed: 1,
          deals: 4,
          opponentHand: Card.parseAll(nothing),
        ).decide(view, lateLegal(view));
        expect(values(d)['knock, discarding K♠'], 48.0);
        expect(errors(d)['knock, discarding K♠'], 0.0);
        final imagined = await TeacherPlayer(
          seed: 1,
          deals: 4,
        ).decide(view, lateLegal(view));
        expect(values(imagined)['knock, discarding K♠'], isNot(48.0));
      });

      test('that shares a card with yours is an error', () {
        final view = unseen();
        expect(
          () => TeacherPlayer(
            seed: 1,
            deals: 4,
            opponentHand: Card.parseAll('K♠ 2♣ 4♣ 6♦ 9♦ J♦ 2♥ 5♥ 7♥ 4♠'),
          ).decideNow(view, lateLegal(view)),
          throwsArgumentError,
        );
      });
    });

    test('a view whose cards do not add up is an error', () {
      final view = late(opponentHas: nothing, stock: '2♠ 3♠');
      final wrong = PlayerView(
        seat: 0,
        hand: view.hand,
        discardPile: view.discardPile.sublist(1),
        stockCount: view.stockCount,
        history: view.history,
        scores: view.scores,
        phase: view.phase,
        handNo: view.handNo,
        takenThisTurn: null,
      );
      expect(
        TeacherPlayer(seed: 1, deals: 4).decide(wrong, lateLegal(wrong)),
        throwsStateError,
      );
    });
  });

  test('the only legal action is played', () async {
    var s = newGame(1);
    s = apply(apply(s, const PassUpcard()), const PassUpcard());
    final d = await TeacherPlayer(seed: 1)
        .decide(viewFor(s, s.turn), legalActions(s));
    expect(d.action, const DrawStock());
  });

  test('one deal has no standard error', () {
    expect(() => TeacherPlayer(seed: 1, deals: 1), throwsArgumentError);
  });

  test('the same seed and position give the same values', () async {
    var differs = false;
    for (final (s, legal) in await positions(2)) {
      final view = viewFor(s, s.turn);
      Future<Decision> play(TeacherPlayer teacher) =>
          teacher.decide(view, legal);
      final teacher = TeacherPlayer(seed: 1, deals: 5);
      final first = await play(teacher);
      expect((await play(teacher)).meta, first.meta);
      final again = await play(TeacherPlayer(seed: 1, deals: 5));
      expect(again.meta, first.meta);
      expect(again.action, first.action);
      final other = await play(TeacherPlayer(seed: 2, deals: 5));
      differs |= '${other.meta}' != '${first.meta}';
    }
    expect(differs, isTrue);
  });

  test('plays the pinned moves with the pinned numbers', () async {
    const path = 'test/look_ahead/pinned.jsonl';
    await for (final line in readPositionLines(path, File(path).openRead())) {
      final s = line.state;
      final pins = (line.fields['teacher']! as List)
          .cast<Map<String, Object?>>();
      for (final goal in TeacherGoal.values) {
        for (final options in const [
          CarefulOptions(),
          CarefulOptions(endKnockAt: 50, savedWeight: 16),
        ]) {
          final reason = 'line ${line.number}, ${goal.name} ${options.label}';
          final pin = pins.singleWhere(
            (p) => p['goal'] == goal.name && p['options'] == options.label,
            orElse: () => fail('no pin: $reason'),
          );
          final d = TeacherPlayer(
            seed: 8,
            deals: 12,
            goal: goal,
            options: options,
          ).decideNow(viewFor(s, s.turn), line.legal);
          expect(d.action.id, pin['move'], reason: reason);
          expect(values(d), pin['values'], reason: reason);
          expect(errors(d), pin['std_errors'], reason: reason);
        }
      }
    }
  });

  test("does not depend on the opponent's cards or the stock order", () async {
    final random = Random(1);
    for (final (s, legal) in await positions(3)) {
      final view = viewFor(s, s.turn);
      final known = knownOpponentCards(view);
      final hidden = [
        ...s.stock,
        for (final card in s.hands[1 - s.turn])
          if (!known.contains(card)) card,
      ]..shuffle(random);
      final hands = [...s.hands]
        ..[1 - s.turn] = [...known, ...hidden.take(10 - known.length)];
      final other = GameState.debug(
        seed: s.seed,
        handNo: s.handNo,
        dealer: s.dealer,
        turn: s.turn,
        phase: s.phase,
        hands: hands,
        stock: hidden.sublist(10 - known.length),
        discardPile: s.discardPile,
        scores: s.scores,
        handsWon: s.handsWon,
        history: s.history,
        takenThisTurn: s.takenThisTurn,
        lastHand: s.lastHand,
        finalScores: s.finalScores,
      );
      expect(other.stock, isNot(s.stock));
      final teacher = TeacherPlayer(seed: 1, deals: 5);
      final d = await teacher.decide(view, legal);
      final e = await teacher.decide(viewFor(other, other.turn), legal);
      expect(e.action, d.action);
      expect(e.meta, d.meta);
    }
  });

  test('goes gin when it can', () async {
    final gins = await positions(
      60,
      every: 1,
      where: (legal) => legal.any((a) => a is Gin || a is BigGin),
    );
    expect(gins.length, greaterThan(20));
    for (final (s, legal) in gins) {
      final d = await TeacherPlayer(
        seed: 1,
        deals: 5,
      ).decide(viewFor(s, s.turn), legal);
      expect(d.action, anyOf(isA<Gin>(), const BigGin()));
    }
  });

  test('with a very high margin always plays the base action', () async {
    final teacher = TeacherPlayer(seed: 1, deals: 5, margin: 1e9);
    var higher = 0;
    for (final (s, legal) in await positions(5, every: 5)) {
      final d = await teacher.decide(viewFor(s, s.turn), legal);
      expect(d.action.id, d.meta['base']);
      if (values(d).values.reduce(max) > values(d)[d.meta['base']]!) higher++;
    }
    // The margin decided, not the values.
    expect(higher, isPositive);
  });

  group('with options', () {
    const end80 = CarefulOptions(endKnockAt: 80);

    test('the name and the meta show them', () async {
      final teacher = TeacherPlayer(seed: 1, deals: 5, options: end80);
      expect(teacher.name, 'teacher+end80');
      expect(
        TeacherPlayer(
          seed: 1,
          goal: TeacherGoal.winChance,
          options: const CarefulOptions(savedWeight: 16),
        ).name,
        'teacher-win+saved16',
      );
      final (s, legal) = (await positions(1)).first;
      final d = await teacher.decide(viewFor(s, s.turn), legal);
      expect(d.meta['options'], 'end80');
      final plain = await TeacherPlayer(
        seed: 1,
        deals: 5,
      ).decide(viewFor(s, s.turn), legal);
      expect(plain.meta.containsKey('options'), isFalse);
    });

    /// Positions of games that reached a score of 80.
    Future<List<(GameState, List<Action>)>> highPositions() async {
      final found = <(GameState, List<Action>)>[];
      for (var seed = 0; found.length < 30; seed++) {
        await playGame(
          [GreedyPlayer(), PatientPlayer()],
          seed,
          onDecision: (s, _, legal, _) {
            if (legal.length > 1 &&
                s.scores.any((x) => x >= 80) &&
                found.length < 30) {
              found.add((s, legal));
            }
          },
        );
      }
      return found;
    }

    test('its base move is that of Careful with the options', () async {
      final teacher = TeacherPlayer(
        seed: 1,
        deals: 2,
        margin: 1e9,
        options: end80,
      );
      for (final (s, legal) in await highPositions()) {
        final view = viewFor(s, s.turn);
        final base = CarefulPlayer(
          readsOpponent: false,
          options: end80,
        ).decideNow(view, legal);
        expect((await teacher.decide(view, legal)).action, base.action);
      }
    });

    test('its playouts use the options and the scores', () async {
      var differs = false;
      for (final (s, legal) in await highPositions()) {
        final view = viewFor(s, s.turn);
        final plain = await TeacherPlayer(
          seed: 1,
          deals: 10,
        ).decide(view, legal);
        final ended = await TeacherPlayer(
          seed: 1,
          deals: 10,
          options: end80,
        ).decide(view, legal);
        differs |= '${values(plain)}' != '${values(ended)}';
      }
      expect(differs, isTrue);
    });
  });

  test('plays legally in 2 games against greedy', () async {
    for (var seed = 0; seed < 2; seed++) {
      final teacher = TeacherPlayer(seed: seed, deals: 5);
      // playGame throws for an illegal action.
      final r = await playGame(
        seed.isEven ? [teacher, GreedyPlayer()] : [GreedyPlayer(), teacher],
        seed,
      );
      expect(r.winner, isNotNull);
    }
  });
}
