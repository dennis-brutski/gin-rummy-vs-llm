/// Settings that change Careful's rules (see `careful_rules.dart`), for trying
/// variants in bot games. The defaults play exactly as Careful always has.
final class CarefulOptions {
  const CarefulOptions({this.endKnockAt, this.savedWeight = 0})
    : assert(savedWeight >= 0);

  /// Once either game score (before the hand) is at least this, knock whenever
  /// the deadwood after the throw is at most 10, instead of asking the knock
  /// formula. Null: never.
  final int? endKnockAt;

  /// The weight of the deadwood points that the unseen cards would save
  /// (`pointsSaved`) in the value of a discard, in the formula's hundredths:
  /// 8 adds 0.08 per point saved. 0: not counted.
  final int savedWeight;

  bool get isDefault => endKnockAt == null && savedWeight == 0;

  /// The options as in a bot name, without the bot: `end80+saved8`, or empty
  /// for the defaults.
  String get label => [
    if (endKnockAt != null) 'end$endKnockAt',
    if (savedWeight != 0) 'saved$savedWeight',
  ].join('+');

  /// What to add to a bot's name: `+end80+saved8`, or nothing.
  String get suffix => isDefault ? '' : '+$label';

  /// Whether a hand with [highestScore], the higher game score before it,
  /// knocks whenever it may.
  bool knocksAtEnd(int highestScore) =>
      endKnockAt != null && highestScore >= endKnockAt!;
}
