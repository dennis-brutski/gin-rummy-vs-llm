import '../player.dart';
import 'careful_player.dart';
import 'greedy_player.dart';
import 'patient_player.dart';
import 'random_player.dart';
import 'teacher_player.dart';

final Map<String, Player Function(int seed)> _bots = {
  'greedy': (_) => GreedyPlayer(),
  'random': RandomPlayer.new,
  'careful': (_) => CarefulPlayer(),
  'patient': (_) => PatientPlayer(),
};

/// What the Teachers value, by name.
final Map<String, TeacherGoal> _teachers = {
  'teacher': TeacherGoal.points,
  'teacher-win': TeacherGoal.winChance,
};

/// The bots without settings; [botByName] also knows the Teachers.
final List<String> botNames = List.unmodifiable(_bots.keys);

/// Every name [botByName] knows, for usage texts.
final String botNamesHelp = [
  ...botNames,
  for (final name in _teachers.keys) '$name[:deals[:margin]]',
].join(', ');

/// Whether [botByName] knows [name].
bool isBotName(String name) => _makerOf(name) != null;

/// The bot called [name]; [seed] is for those that play at random. A Teacher,
/// `teacher` or `teacher-win`, may have its number of deals (at least 2) and
/// its margin after the name: `teacher:40` or `teacher:40:2`.
///
/// Throws an [ArgumentError] for any other name.
Player botByName(String name, int seed) {
  final make = _makerOf(name);
  if (make == null) {
    throw ArgumentError.value(
      name,
      'name',
      'no such bot; valid names are $botNamesHelp',
    );
  }
  return make(seed);
}

Player Function(int seed)? _makerOf(String name) =>
    _bots[name] ?? _teacherMaker(name);

Player Function(int seed)? _teacherMaker(String name) {
  final parts = name.split(':');
  final goal = _teachers[parts.first];
  if (goal == null || parts.length > 3) return null;
  if (parts.length == 1) {
    return (seed) => TeacherPlayer(seed: seed, goal: goal);
  }
  final deals = int.tryParse(parts[1]);
  if (deals == null || deals < 2) return null;
  if (parts.length == 2) {
    return (seed) => TeacherPlayer(seed: seed, deals: deals, goal: goal);
  }
  final margin = double.tryParse(parts[2]);
  // False for NaN too.
  if (margin == null || !(margin >= 0)) return null;
  return (seed) =>
      TeacherPlayer(seed: seed, deals: deals, margin: margin, goal: goal);
}
