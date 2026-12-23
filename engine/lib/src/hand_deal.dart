// The dealing network: which cards the opponent may hold, dealt one at a time,
// so that each card fits those dealt before it. Its inputs are the same in
// training and play: change them only with new weights.
import 'dart:math';
import 'dart:typed_data';

import 'bots/net_player.dart';
import 'fast_hand.dart';
import 'hand_guess.dart';
import 'known_cards.dart';
import 'view.dart';

/// [guessInputs], the cards dealt so far (52) and how many are still to deal,
/// divided by 10.
const dealInputs = guessInputs + 52 + 1;

/// One output per card: the higher, the likelier it is dealt next.
const dealOutputs = 52;

/// A deal of the cards a player can't see, as bits (see `fast_hand.dart`):
/// the opponent's hand, and the stock with its top card last.
typedef ImaginedDeal = ({int hand, List<int> stock});

/// [count] deals the player of [view] may be up against. The dealing network
/// [net] deals the opponent's hidden cards one at a time, each by the softmax
/// of its outputs over the unseen cards that are left; the other unseen cards,
/// shuffled, are the stock.
List<ImaginedDeal> imagineDeals(
  PlayerView view,
  NetWeights net, {
  required int count,
  required Random random,
}) {
  final known = cardsToBits(knownOpponentCards(view));
  final unseen = unseenCards(view);
  final missing = 10 - bitsToCards(known).length;
  final unseenCount = bitsToCards(unseen).length;
  if (unseenCount != missing + view.stockCount) {
    throw StateError(
      '$unseenCount unseen cards in the view, '
      'not ${missing + view.stockCount}',
    );
  }

  final x = Float64List(dealInputs)..setAll(0, guessFeatures(view));
  // The first card's scores are the same for every deal.
  Float64List? first;
  int dealHand() {
    x.fillRange(guessInputs, dealInputs, 0);
    var dealt = 0;
    for (var left = missing; left > 0; left--) {
      x[dealInputs - 1] = left / 10;
      final scores = dealt == 0 ? first ??= net.forward(x) : net.forward(x);
      final card = _draw(unseen & ~dealt, scores, random);
      dealt |= card;
      x[guessInputs + card.bitLength - 1] = 1;
    }
    return known | dealt;
  }

  return List.generate(count, (_) {
    final hand = dealHand();
    final stock = [
      for (var rest = unseen & ~hand; rest != 0; rest &= rest - 1) rest & -rest,
    ];
    return (hand: hand, stock: stock..shuffle(random));
  });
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
