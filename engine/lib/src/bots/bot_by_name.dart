import '../player.dart';
import 'careful_player.dart';
import 'greedy_player.dart';
import 'patient_player.dart';
import 'random_player.dart';

final Map<String, Player Function(int seed)> _bots = {
  'greedy': (_) => GreedyPlayer(),
  'random': RandomPlayer.new,
  'careful': (_) => CarefulPlayer(),
  'patient': (_) => PatientPlayer(),
};

/// The names [botByName] knows.
final List<String> botNames = List.unmodifiable(_bots.keys);

/// The bot called [name]; [seed] is for those that play at random.
///
/// Throws an [ArgumentError] for a name not in [botNames].
Player botByName(String name, int seed) {
  final make = _bots[name];
  if (make == null) {
    throw ArgumentError.value(
      name,
      'name',
      'no such bot; valid names are ${botNames.join(', ')}',
    );
  }
  return make(seed);
}
