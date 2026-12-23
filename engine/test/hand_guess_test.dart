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
        final x = guessFeatures(SeatKnowledge.of(view));
        // The same view with the opponent's unknown cards swapped with the stock.
        final other = viewFor(_swapped(s, seat), seat);
        expect(guessFeatures(SeatKnowledge.of(other)), x);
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
        final unseen = SeatKnowledge.of(view).unseen;
        if (known.isNotEmpty) withKnown++;
        var hidden = 0.0;
        for (final card in fullDeck()) {
          final bit = cardsToBits([card]);
          final chance = chances[card]!;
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
        final unseen = SeatKnowledge.of(view).unseen;
        var hidden = 0.0;
        for (final card in fullDeck()) {
          final bit = cardsToBits([card]);
          if (known.contains(card)) {
            expect(chances[card], 1.0, reason: '$card is known');
          } else if (unseen & bit != 0) {
            hidden += chances[card]!;
          }
        }
        expect(hidden, closeTo(11 - known.length, 1e-9));
        checked++;
      },
    );
    expect(checked, greaterThan(10));
  });

  group('holdingChances', () {
    final known = bits('Q♥');
    final unseen = bits('A♠ 2♠ 3♠ 4♠ 5♠ 6♠ 7♠ 8♠ 9♠ 10♠ J♠ Q♠');
    final outputs = List<double>.generate(52, (i) => (i % 7) / 3);

    test('takes the hand size: 11 cards, the known ones and 10 others', () {
      final chances = holdingChances(
        known: known,
        unseen: unseen,
        outputs: outputs,
        handSize: 11,
      );
      expect(chances.values.sum, closeTo(11, 1e-9));
      expect(chances[Card.parse('Q♥')], 1);
    });

    test('gives the unseen cards nothing when the whole hand is known', () {
      final eleven = bits('A♥ 2♥ 3♥ 4♥ 5♥ 6♥ 7♥ 8♥ 9♥ 10♥ J♥');
      for (final handSize in [10, 11]) {
        final chances = holdingChances(
          known: eleven,
          unseen: unseen,
          outputs: outputs,
          handSize: handSize,
        );
        expect(chances.values.sum, closeTo(11, 1e-9));
        for (final card in bitsToCards(eleven)) {
          expect(chances[card], 1.0);
        }
      }
    });

    test("each card's chance is that of the hands that hold it", () {
      // 3 of 5 cards: 10 hands, few enough to go through.
      final five = bits('A♠ 2♠ 3♠ 4♠ 5♠');
      final seven = bits('6♥ 7♥ 8♥ 9♥ 10♥ J♥ Q♥');
      final hands = _threeOf(five);
      expect(hands, hasLength(10));
      // A hand is as likely as the product of e^output over its cards.
      double oddsOf(int hand) => exp(
        bitsToCards(hand)
            .map((c) => outputs[cardsToBits([c]).bitLength - 1])
            .sum,
      );
      final total = hands.map(oddsOf).sum;

      final chances = holdingChances(
        known: seven,
        unseen: five,
        outputs: outputs,
      );
      for (final card in bitsToCards(five)) {
        final holding = hands.where((h) => h & cardsToBits([card]) != 0);
        expect(
          chances[card],
          closeTo(holding.map(oddsOf).sum / total, 1e-9),
          reason: '$card',
        );
      }
      for (final card in bitsToCards(seven)) {
        expect(chances[card], 1.0);
      }
      expect(chances.values.sum, closeTo(10, 1e-9));
    });
  });
}

/// Every choice of 3 of [cards].
List<int> _threeOf(int cards) {
  final all = [
    for (final card in bitsToCards(cards)) cardsToBits([card]),
  ];
  return [
    for (var i = 0; i < all.length; i++)
      for (var j = i + 1; j < all.length; j++)
        for (var k = j + 1; k < all.length; k++) all[i] | all[j] | all[k],
  ];
}

extension on Iterable<double> {
  double get sum => fold(0, (a, b) => a + b);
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
