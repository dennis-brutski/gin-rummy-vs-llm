// The dealing network: which cards the opponent may hold, dealt one at a time,
// so that each card fits those dealt before it. Its inputs are the same in
// training and play: change them only with new weights.
import 'dart:math';
import 'dart:typed_data';

import 'guess_layout.dart';
import 'hand_guess.dart';
import 'net_weights.dart';
import 'seat_knowledge.dart';

/// A deal of the cards a player can't see, as bits (see `fast_hand.dart`):
/// the opponent's hand, and the stock with its top card last.
typedef ImaginedDeal = ({int hand, List<int> stock});

/// Makes the deals a player who knows [seen] may be up against. The dealing
/// network [net] deals the opponent's hidden cards one at a time, each by the
/// softmax of its outputs over the unseen cards that are left; the other unseen
/// cards, shuffled, are the stock.
///
/// What is the same for every deal is worked out once.
final class ViewDealer {
  /// Throws a [StateError] if the unseen cards of [seen] don't add up.
  ViewDealer(this.seen, this.net, {required this.seed}) {
    seen.checkUnseen();
  }

  final SeatKnowledge seen;
  final NetWeights net;

  /// Each deal's random numbers come from this and its number.
  final int seed;

  /// The inputs before a card is dealt.
  late final Float64List _start = _startInputs();

  /// The scores for the first card.
  late final Float64List _firstScores = net.forward(_start);

  Float64List _startInputs() {
    final x = Float64List(dealInputs)
      ..setAll(DealInput.guess.start, guessFeatures(seen));
    x[DealInput.left.start] = seen.missing / 10;
    return x;
  }

  /// Deal number [n]: always the same one, whichever deals were made before.
  ImaginedDeal deal(int n) {
    final random = Random(seed * 1000003 + n);
    final hand = _dealHand(random);
    final stock = [
      for (var rest = seen.unseen & ~hand; rest != 0; rest &= rest - 1)
        rest & -rest,
    ];
    return (hand: hand, stock: stock..shuffle(random));
  }

  int _dealHand(Random random) {
    final x = Float64List.fromList(_start);
    var dealt = 0;
    for (var left = seen.missing; left > 0; left--) {
      x[DealInput.left.start] = left / 10;
      final scores = dealt == 0 ? _firstScores : net.forward(x);
      final card = _draw(seen.unseen & ~dealt, scores, random);
      dealt |= card;
      DealInput.dealt.setCards(x, card);
    }
    return seen.opponentHolds | dealt;
  }
}

/// One card of [cards], by the softmax of its [scores].
int _draw(int cards, Float64List scores, Random random) {
  final choices = [
    for (var rest = cards; rest != 0; rest &= rest - 1) rest & -rest,
  ];
  double score(int card) => scores[card.bitLength - 1];
  // Without the highest score subtracted, exp could overflow.
  final highest = choices.map(score).reduce(max);
  final odds = [for (final card in choices) exp(score(card) - highest)];
  var at = random.nextDouble() * odds.reduce((a, b) => a + b);
  for (final (i, card) in choices.indexed) {
    at -= odds[i];
    if (at < 0) return card;
  }
  // Only rounding leads here.
  return choices.last;
}
