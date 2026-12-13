import '../actions.dart';
import '../player.dart';
import '../view.dart';
import 'greedy_player.dart';

/// Plays as [GreedyPlayer] but never knocks: it waits for gin or big gin.
/// Exposes bots that only do well against early knockers. Deterministic.
///
/// For measuring only, never a source of training labels.
final class PatientPlayer implements Player {
  PatientPlayer();

  final _greedy = GreedyPlayer();

  @override
  String get name => 'patient';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) =>
      // Greedy throws the same card when it may not knock.
      _greedy.decide(view, [
        for (final a in legal)
          if (a is! Knock) a,
      ]);
}
