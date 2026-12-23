// Where each number of the small network's inputs and outputs stands. The
// weights in use depend on it: change it only with new weights, and then write
// train/net/layout.json again with bin/net_layout.dart.
import 'dart:convert';
import 'dart:typed_data';

/// A run of inputs or outputs of the network.
final class NetBlock {
  const NetBlock(this.name, this.start, this.length) : perCard = false;

  /// A block with one number per card, by suit and then rank.
  const NetBlock.cards(this.name, this.start) : length = 52, perCard = true;

  final String name;
  final int start;
  final int length;
  final bool perCard;

  /// Sets the numbers of [cards] (bits, see `fast_hand.dart`) to [value] in
  /// [x], the inputs of a network: for a block with one number per card.
  void setCards(Float64List x, int cards, [double value = 1]) {
    for (var rest = cards; rest != 0; rest &= rest - 1) {
      x[start + (rest & -rest).bitLength - 1] = value;
    }
  }
}

/// How many inputs the network has: the length of [NetInput.all].
const netInputs = 52 * 8 + 3 + 4 + 5 + 52 + netOutputs;

/// How many outputs the network has: the length of [NetOutput.all].
const netOutputs = 3 + 52 * 3 + 1;

/// The blocks of the inputs. Numbers are scaled to about 0–1.
abstract final class NetInput {
  static const hand = NetBlock.cards('hand', 0);
  static const discardPile = NetBlock.cards('discard_pile', 52);
  static const discardTop = NetBlock.cards('discard_top', 104);

  /// Cards the opponent must hold.
  static const opponentHolds = NetBlock.cards('opponent_holds', 156);

  /// Cards the opponent threw this hand.
  static const opponentThrew = NetBlock.cards('opponent_threw', 208);

  /// The card taken this turn.
  static const taken = NetBlock.cards('taken', 260);

  /// Upcard, draw, discard.
  static const phase = NetBlock('phase', 312, 3);

  /// The player's own score, then the opponent's.
  static const scores = NetBlock('scores', 315, 2);
  static const stock = NetBlock('stock', 317, 1);

  /// How many cards were thrown this hand.
  static const thrown = NetBlock('thrown', 318, 1);

  // Help the network can't easily work out itself.

  /// Per hand card the deadwood without it.
  static const deadwoodWithout = NetBlock.cards('deadwood_without', 319);

  /// The unseen cards that would join a meld.
  static const completing = NetBlock.cards('completing', 371);
  static const deadwood = NetBlock('deadwood', 423, 1);

  /// The lowest deadwood after a throw.
  static const lowestAfterThrow = NetBlock('lowest_after_throw', 424, 1);

  /// The lowest deadwood after taking the top card.
  static const lowestAfterTake = NetBlock('lowest_after_take', 425, 1);

  /// Whether the top card joins a meld.
  static const topJoins = NetBlock('top_joins', 426, 1);

  /// How many unseen cards would join a meld.
  static const completingCount = NetBlock('completing_count', 427, 1);

  /// The cards the opponent refused by drawing from the stock.
  static const refused = NetBlock.cards('refused', 428);

  /// Careful's move (without reading the opponent), the Teacher's base move,
  /// as one of the outputs: inside, it is laid out as [NetOutput.all].
  static const carefulMove = NetBlock('careful_move', 480, netOutputs);

  static const all = [
    hand, discardPile, discardTop, opponentHolds, opponentThrew, taken, //
    phase, scores, stock, thrown, deadwoodWithout, completing, deadwood,
    lowestAfterThrow, lowestAfterTake, topJoins, completingCount, refused,
    carefulMove,
  ];
}

/// The blocks of the outputs, one number per move.
abstract final class NetOutput {
  static const drawStock = NetBlock('draw_stock', 0, 1);
  static const pass = NetBlock('pass', 1, 1);
  static const take = NetBlock('take', 2, 1);
  static const discard = NetBlock.cards('discard', 3);
  static const knock = NetBlock.cards('knock', 55);
  static const gin = NetBlock.cards('gin', 107);
  static const bigGin = NetBlock('big_gin', 159, 1);

  static const all = [drawStock, pass, take, discard, knock, gin, bigGin];
}

/// The layout as train/net/layout.json holds it for train/net/layout.py.
String netLayoutJson() {
  String blocks(List<NetBlock> all) => [
    for (final b in all)
      '    ${jsonEncode({'name': b.name, 'start': b.start, 'length': b.length, 'per_card': b.perCard})}',
  ].join(',\n');
  return '{\n'
      '  "inputs": [\n${blocks(NetInput.all)}\n  ],\n'
      '  "outputs": [\n${blocks(NetOutput.all)}\n  ]\n'
      '}\n';
}
