/// Who can take a seat that no human plays: a downloaded model or a built-in
/// bot.
abstract interface class Opponent {
  /// Stable id: saved games name the player by it.
  String get id;

  /// What screens call it.
  String get label;

  /// One line about it, shown where an opponent is picked.
  String get detail;
}
