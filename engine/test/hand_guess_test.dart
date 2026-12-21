import 'dart:math';
import 'dart:typed_data';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:test/test.dart';

int bits(String cards) => cardsToBits(Card.parseAll(cards));

void main() {
  test('the inputs show nothing the player cannot see', () async {
    var checked = 0;
    await playGame(
      [CarefulPlayer(), GreedyPlayer()],
      7,
      onDecision: (s, seat, _, _) {
        final view = viewFor(s, seat);
        final x = guessFeatures(view);
        // The same view with the opponent's unknown cards swapped with the stock.
        final other = viewFor(_swapped(s, seat), seat);
        expect(guessFeatures(other), x);
        expect(x.length, guessInputs);
        checked++;
      },
    );
    expect(checked, greaterThan(10));
  });

  test('guessChances: 1 for known cards, 0 for seen ones, the hidden add up '
      'to the cards still hidden', () async {
    final net = _randomGuessNet(3);
    var checked = 0;
    var withKnown = 0;
    await playGame(
      [CarefulPlayer(), GreedyPlayer()],
      5,
      onDecision: (s, seat, _, _) {
        final view = viewFor(s, seat);
        final chances = guessChances(view, net);
        expect(chances, hasLength(52));
        final known = knownOpponentCards(view);
        final unseen = unseenCards(view);
        if (known.isNotEmpty) withKnown++;
        var hidden = 0.0;
        for (final card in fullDeck()) {
          final bit = cardsToBits([card]);
          final chance = chances[bit.bitLength - 1];
          if (known.contains(card)) {
            expect(chance, 1.0, reason: '$card is known');
          } else if (unseen & bit == 0) {
            expect(chance, 0.0, reason: '$card is seen');
          } else {
            expect(chance, inInclusiveRange(0, 1));
            hidden += chance;
          }
        }
        expect(hidden, closeTo(10 - known.length, 1e-9));
        checked++;
      },
    );
    expect(checked, greaterThan(10));
    expect(withKnown, greaterThan(0));
  });

  test('guessChances: an 11-card hand during its discard phase has 11 cards '
      'of chance, less the known ones', () async {
    final net = _randomGuessNet(4);
    var checked = 0;
    await playGame(
      [CarefulPlayer(), GreedyPlayer()],
      6,
      onDecision: (s, seat, _, _) {
        if (s.phase != Phase.discard) return;
        // The seat that is not deciding guesses the deciding seat's 11 cards.
        final guessed = s.hands[seat];
        expect(guessed, hasLength(11));
        final view = viewFor(s, 1 - seat);
        final chances = guessChances(view, net, handSize: guessed.length);
        final known = knownOpponentCards(view);
        final unseen = unseenCards(view);
        var hidden = 0.0;
        for (final card in fullDeck()) {
          final bit = cardsToBits([card]);
          if (known.contains(card)) {
            expect(chances[bit.bitLength - 1], 1.0, reason: '$card is known');
          } else if (unseen & bit != 0) {
            hidden += chances[bit.bitLength - 1];
          }
        }
        expect(hidden, closeTo(11 - known.length, 1e-9));
        checked++;
      },
    );
    expect(checked, greaterThan(10));
  });

  group('HandDealer', () {
    final known = bits('Q♥');
    final unseen = bits('Q♥ A♠ 2♠ 3♠ 4♠ 5♠ 6♠ 7♠ 8♠ 9♠ 10♠ J♠ Q♠');
    final outputs = List<double>.generate(52, (i) => (i % 7) / 3);

    test('deals the known cards and 9 unseen ones', () {
      final dealer = HandDealer(
        known: known,
        unseen: unseen & ~known,
        outputs: outputs,
      );
      final random = Random(1);
      for (var i = 0; i < 200; i++) {
        final hand = dealer.deal(random);
        expect(bitsToCards(hand), hasLength(10));
        expect(hand & known, known);
        expect(hand & ~(known | unseen), 0);
      }
    });

    test('takes the hand size: 11 cards, the known ones and 10 dealt', () {
      final dealer = HandDealer(
        known: known,
        unseen: unseen & ~known,
        outputs: outputs,
        handSize: 11,
      );
      expect(dealer.missing, 10);
      final random = Random(3);
      for (var i = 0; i < 50; i++) {
        expect(bitsToCards(dealer.deal(random)), hasLength(11));
      }
      expect(dealer.chances().reduce((a, b) => a + b), closeTo(11, 1e-9));
    });

    test('deals nothing when every card of the hand is known', () {
      final eleven = bits('A♥ 2♥ 3♥ 4♥ 5♥ 6♥ 7♥ 8♥ 9♥ 10♥ J♥');
      for (final handSize in [10, 11]) {
        final dealer = HandDealer(
          known: eleven,
          unseen: unseen & ~known,
          outputs: outputs,
          handSize: handSize,
        );
        expect(dealer.missing, 0);
        expect(dealer.deal(Random(4)), eleven);
        final chances = dealer.chances();
        expect(chances.reduce((a, b) => a + b), closeTo(11, 1e-9));
        for (final card in bitsToCards(eleven)) {
          expect(chances[cardsToBits([card]).bitLength - 1], 1.0);
        }
      }
    });

    test('deals each hand as often as its chance says', () {
      // 3 of 5 cards: 10 hands, few enough to count.
      final five = bits('A♠ 2♠ 3♠ 4♠ 5♠');
      final seven = bits('6♥ 7♥ 8♥ 9♥ 10♥ J♥ Q♥');
      final dealer = HandDealer(known: seven, unseen: five, outputs: outputs);
      final counts = <int, int>{};
      final random = Random(2);
      const n = 40000;
      for (var i = 0; i < n; i++) {
        counts.update(dealer.deal(random), (c) => c + 1, ifAbsent: () => 1);
      }
      expect(counts, hasLength(10));
      var total = 0.0;
      for (final MapEntry(key: hand, value: count) in counts.entries) {
        final chance = exp(dealer.logChance(hand));
        total += chance;
        expect(count / n, closeTo(chance, 0.01));
      }
      expect(total, closeTo(1, 1e-9));

      // Each card's chance is the chance of the hands that hold it.
      final chances = dealer.chances();
      for (final card in bitsToCards(five | seven)) {
        final bit = cardsToBits([card]);
        var held = 0.0;
        for (final hand in counts.keys) {
          if (hand & bit != 0) held += exp(dealer.logChance(hand));
        }
        expect(chances[bit.bitLength - 1], closeTo(held, 1e-9));
      }
      expect(chances.reduce((a, b) => a + b), closeTo(10, 1e-9));
    });
  });
}

/// [s] with the cards the player of [seat] can't know swapped between the
/// opponent's hand and the stock: as many as the stock allows.
GameState _swapped(GameState s, int seat) {
  final view = viewFor(s, seat);
  final known = knownOpponentCards(view);
  final hand = [...s.hands[1 - seat]];
  final stock = [...s.stock];
  for (var i = 0, j = 0; i < hand.length && j < stock.length; i++) {
    if (known.contains(hand[i])) continue;
    final card = hand[i];
    hand[i] = stock[j];
    stock[j] = card;
    j++;
  }
  return GameState.debug(
    seed: s.seed,
    handNo: s.handNo,
    dealer: s.dealer,
    turn: s.turn,
    phase: s.phase,
    hands: [for (var p = 0; p < 2; p++) p == seat ? s.hands[p] : hand],
    stock: stock,
    discardPile: s.discardPile,
    scores: s.scores,
    handsWon: s.handsWon,
    history: s.history,
    takenThisTurn: s.takenThisTurn,
    lastHand: null,
    finalScores: null,
  );
}

/// A small network of the guess's sizes with random weights.
NetWeights _randomGuessNet(int seed) {
  final random = Random(seed);
  Float64List numbers(int n) => Float64List.fromList([
    for (var i = 0; i < n; i++) random.nextDouble() - 0.5,
  ]);
  return NetWeights([
    (w: numbers(8 * guessInputs), b: numbers(8)),
    (w: numbers(guessOutputs * 8), b: numbers(guessOutputs)),
  ]);
}
