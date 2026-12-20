/// Who can take a seat that no human plays: a downloaded model or a built-in
/// bot.
abstract interface class Opponent {
  /// Stable id: saved games name the player by it.
  String get id;

  /// What screens call it.
  String get label;

  /// One or two sentences on how it plays, shown where an opponent is picked.
  String get description;

  /// How hard it is to beat; bots only, null for models.
  Level? get level;

  /// One line on what it is (built in and its speed, or a model's size),
  /// shown under [description] where an opponent is picked.
  String get detail;
}

/// The difficulty ladder of the bots.
enum Level {
  easy('Easy'),
  medium('Medium'),
  hard('Hard'),
  hardest('Hardest');

  const Level(this.label);

  /// What screens call it.
  final String label;
}
