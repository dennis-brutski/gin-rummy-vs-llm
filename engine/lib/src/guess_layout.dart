// Where each input of the guessing and the dealing network stands. The weights
// in use depend on it: change it only with new weights.
import 'bots/net_layout.dart';

/// How many inputs the guessing network has: the length of [GuessInput.all].
const guessInputs = 52 * 21 + 3 + 5;

/// One output per card: the higher, the likelier the opponent holds it.
const guessOutputs = 52;

/// How many inputs the dealing network has: the length of [DealInput.all].
const dealInputs = guessInputs + 52 + 1;

/// One output per card: the higher, the likelier it is dealt next.
const dealOutputs = 52;

/// The blocks of the guessing network's inputs. Numbers are scaled to about
/// 0–1.
abstract final class GuessInput {
  static const hand = NetBlock.cards('hand', 0);
  static const discardPile = NetBlock.cards('discard_pile', 52);
  static const discardTop = NetBlock.cards('discard_top', 104);

  /// Cards the opponent must hold.
  static const opponentHolds = NetBlock.cards('opponent_holds', 156);
  static const unseen = NetBlock.cards('unseen', 208);

  /// The upcard, if the opponent passed it.
  static const passedUpcard = NetBlock.cards('passed_upcard', 260);

  // What the opponent threw, refused and took this hand, each as 1 and, as
  // recent, as 0.8 per turn since.
  static const threw = NetBlock.cards('threw', 312);
  static const threwRecent = NetBlock.cards('threw_recent', 364);
  static const refused = NetBlock.cards('refused', 416);
  static const refusedRecent = NetBlock.cards('refused_recent', 468);
  static const took = NetBlock.cards('took', 520);
  static const tookRecent = NetBlock.cards('took_recent', 572);

  /// What it threw, refused and took in each of its last turns, the newest
  /// turn first.
  static const lastTurns = [
    (
      threw: NetBlock.cards('threw_last', 624),
      refused: NetBlock.cards('refused_last', 676),
      took: NetBlock.cards('took_last', 728),
    ),
    (
      threw: NetBlock.cards('threw_2nd_last', 780),
      refused: NetBlock.cards('refused_2nd_last', 832),
      took: NetBlock.cards('took_2nd_last', 884),
    ),
    (
      threw: NetBlock.cards('threw_3rd_last', 936),
      refused: NetBlock.cards('refused_3rd_last', 988),
      took: NetBlock.cards('took_3rd_last', 1040),
    ),
  ];

  /// Upcard, draw, discard.
  static const phase = NetBlock('phase', 1092, 3);
  static const stock = NetBlock('stock', 1095, 1);

  /// How many cards were thrown this hand.
  static const thrown = NetBlock('thrown', 1096, 1);

  /// How many of the opponent's cards aren't known.
  static const missing = NetBlock('missing', 1097, 1);

  /// The player's own score, then the opponent's.
  static const scores = NetBlock('scores', 1098, 2);

  static final all = [
    hand, discardPile, discardTop, opponentHolds, unseen, passedUpcard, //
    threw, threwRecent, refused, refusedRecent, took, tookRecent,
    for (final turn in lastTurns) ...[turn.threw, turn.refused, turn.took],
    phase, stock, thrown, missing, scores,
  ];
}

/// The blocks of the dealing network's inputs.
abstract final class DealInput {
  /// All of [GuessInput].
  static const guess = NetBlock('guess', 0, guessInputs);

  /// The cards dealt so far.
  static const dealt = NetBlock.cards('dealt', guessInputs);

  /// How many cards are still to deal, divided by 10.
  static const left = NetBlock('left', guessInputs + 52, 1);

  static const all = [guess, dealt, left];
}
