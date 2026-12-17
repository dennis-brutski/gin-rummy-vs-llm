import 'package:gin_llm/gin_llm.dart';

/// Where the decisions of the models and the ends of games are logged.
abstract interface class DecisionLogStore {
  /// Appends the decisions and the end of the game [gameId].
  DecisionLog ofGame(String gameId);

  /// The logged decisions of the game [gameId]; empty when it has none.
  Future<List<LoggedDecision>> decisions(String gameId);

  /// Every logged game and decision, in order; empty when there is no log yet.
  Future<List<LogRecord>> records();

  /// Offers the log to other apps. False when there is no log yet.
  Future<bool> export();
}

/// The reasons of one game's [decisions] by hand number and turn, as
/// `replaySteps` takes them.
Map<(int, int), String?> reasonsByMove(Iterable<LoggedDecision> decisions) => {
  for (final d in decisions)
    if (d case LoggedDecision(:final handNo?, :final turn?))
      (handNo, turn): d.reason,
};
