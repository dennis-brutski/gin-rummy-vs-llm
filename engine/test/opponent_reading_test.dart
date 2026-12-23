import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_engine/src/fast_hand.dart';
import 'package:gin_engine/src/opponent_reading.dart';
import 'package:test/test.dart';

List<Card> h(String s) => Card.parseAll(s);
int bits(String cards) => cardsToBits(h(cards));

OpponentTurn turn({String taken = '', String refused = '', String? threw}) =>
    (taken: bits(taken), refused: bits(refused), thrown: bits(threw ?? ''));

final tookQueen = turn(taken: 'Q♥', threw: 'J♥');

int queens(int hand) => bitsToCards(hand).where((c) => c.rank == 12).length;

void main() {
  group('surpriseOf', () {
    test('a queen taken for queens is no surprise, a lone queen is', () {
      expect(surpriseOf(bits('Q♥ Q♠ Q♦ 2♣ 3♣ 4♣ 5♦ 7♠ 9♦ A♥'), [tookQueen]), 0);
      // The same deadwood with the J♥ instead of the Q♥: one point. Throwing
      // the J♥ itself is as good as anything.
      expect(surpriseOf(bits('Q♥ 8♠ 6♦ 2♣ 3♣ 4♣ 5♦ 7♠ 9♦ A♥'), [tookQueen]), 1);
    });

    test('a card taken and thrown again later says nothing', () {
      expect(surpriseOf(bits('8♠ 6♦ 2♣ 3♣ 4♣ 5♦ 7♠ 9♦ A♥ 2♦'), [tookQueen]), 0);
    });

    test('a hand that would have kept the thrown card', () {
      final threw = [turn(threw: '7♥')];
      // With 7♠ 7♦ the 7♥ would have made a set.
      expect(surpriseOf(bits('7♠ 7♦ 2♣ 3♣ 4♣ A♥ 4♦ 5♠ 9♦ 3♠'), threw), 1);
      // With the K♠ it would have thrown that.
      expect(surpriseOf(bits('A♥ 2♦ 2♣ 3♣ 4♣ 4♦ 5♠ 6♦ 3♠ K♠'), threw), 1);
      expect(surpriseOf(bits('A♥ 2♦ 2♣ 3♣ 4♣ 4♦ 5♠ 6♦ 3♠ 5♣'), threw), 0);
    });

    test('the card just taken is no card it could have thrown instead', () {
      // Only throwing the K♠ would have been better than throwing the 7♥. But
      // holding the K♠ instead of the 7♥ makes no sense.
      expect(
        surpriseOf(bits('A♥ 2♦ 2♣ 3♣ 4♣ 4♦ 5♠ 6♦ 3♠ K♠'), [
          turn(taken: 'K♠', threw: '7♥'),
        ]),
        1,
      );
    });

    test('a hand that would have wanted the refused card', () {
      final refused = [turn(refused: '7♥', threw: 'K♥')];
      expect(surpriseOf(bits('7♠ 7♦ 2♣ 3♣ 4♣ A♥ 4♦ 5♠ 9♦ 3♠'), refused), 1);
      expect(surpriseOf(bits('7♠ 6♠ 2♣ 3♣ 4♣ A♥ 4♦ 5♠ A♦ 3♠'), refused), 0);
    });

    test('skips a check whose card is in the hand again', () {
      const hand = '7♥ 7♠ 7♦ 2♣ 3♣ 4♣ A♥ 4♦ 5♠ K♠';
      expect(surpriseOf(bits(hand), [turn(threw: '7♥')]), 0);
      expect(surpriseOf(bits(hand), [turn(refused: '7♥', threw: 'K♥')]), 0);
      expect(surpriseOf(bits(hand), [turn(taken: 'K♠', threw: '7♥')]), 0);
    });

    test('each older turn counts 0.8 times the one after it', () {
      final hand = bits('A♥ 2♦ 2♣ 3♣ 4♣ 4♦ 5♠ 6♦ 3♠ K♠');
      final odd = turn(threw: '7♥');
      final fine = turn(threw: 'K♥');
      expect(surpriseOf(hand, [fine, odd]), 1);
      expect(surpriseOf(hand, [odd, fine]), closeTo(0.8, 1e-9));
      expect(surpriseOf(hand, [odd, fine, odd]), closeTo(1.64, 1e-9));
      // 0.8^13 is 0.055, 0.8^14 is 0.044.
      List<OpponentTurn> ago(int n) => [odd, for (var i = 0; i < n; i++) fine];
      expect(surpriseOf(hand, ago(13)), closeTo(0.055, 0.001));
      expect(surpriseOf(hand, ago(14)), 0);
    });
  });

  group('imagineHand', () {
    final known = bits('Q♥');
    final unseen =
        cardsToBits(fullDeck()) & ~bits('Q♥ J♥ 2♣ 5♦ 6♠ 8♥ 9♣ 10♠ K♦ A♠ 3♥');

    test('holds the known cards and 10 in all, the rest unseen ones', () {
      final random = Random(1);
      for (final turns in [
        <OpponentTurn>[],
        [tookQueen],
      ]) {
        for (var i = 0; i < 50; i++) {
          final hand = imagineHand(
            known: known,
            unseen: unseen,
            turns: turns,
            random: random,
          );
          expect(bitsToCards(hand), hasLength(10));
          expect(hand & known, known);
          expect(hand & ~(known | unseen), 0);
        }
      }
    });

    test('after Q♥ taken and J♥ thrown, queens are twice as likely', () {
      int withThreeQueens(List<OpponentTurn> turns) {
        final random = Random(2);
        var count = 0;
        for (var i = 0; i < 200; i++) {
          final hand = imagineHand(
            known: known,
            unseen: unseen,
            turns: turns,
            random: random,
          );
          if (queens(hand) >= 3) count++;
        }
        return count;
      }

      final atRandom = withThreeQueens(const []);
      expect(atRandom, isPositive);
      expect(withThreeQueens([tookQueen]), greaterThanOrEqualTo(2 * atRandom));
    });

    test('finds more of the real cards than random hands do', () async {
      final positions = <(PlayerView, int)>[];
      for (var seed = 0; seed < 30; seed++) {
        final players = [GreedyPlayer(), CarefulPlayer()];
        var count = 0;
        await playGame(
          seed.isOdd ? players.reversed.toList() : players,
          seed,
          onDecision: (s, seat, _, _) {
            final view = viewFor(s, seat);
            final turns = SeatKnowledge.of(view).opponentTurns;
            if (turns.isEmpty || count++ % 4 != 0) return;
            positions.add((view, cardsToBits(s.hands[1 - seat])));
          },
        );
      }

      final random = Random(3);
      var read = 0;
      var dealt = 0;
      for (final (view, real) in positions) {
        final SeatKnowledge(opponentHolds: known, :unseen, :opponentTurns) =
            SeatKnowledge.of(view);
        int hits(List<OpponentTurn> turns) {
          final hand = imagineHand(
            known: known,
            unseen: unseen,
            turns: turns,
            random: random,
          );
          return bitsToCards(hand & real & ~known).length;
        }

        for (var i = 0; i < 3; i++) {
          read += hits(opponentTurns);
          dealt += hits(const []);
        }
      }
      // A trial gave 32% against 28%; this asks for a quarter of that gain, so
      // that it does not pass by luck.
      expect(read, greaterThan(dealt * 1.04));
    });
  });
}
