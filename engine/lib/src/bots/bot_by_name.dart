import '../careful_options.dart';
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

/// The options that Careful and the Teachers may have after their names.
const String _optionsHelp = '[+end<T>][+saved<W>]';

/// Every name [botByName] knows, for usage texts.
final String botNamesHelp = [
  for (final name in botNames)
    name == 'careful' ? '$name$_optionsHelp' : name,
  for (final name in _teachers.keys) '$name[:deals[:margin]]$_optionsHelp',
].join(', ');

/// Whether [botByName] knows [name].
bool isBotName(String name) => _makerOf(name) != null;

/// The bot called [name]; [seed] is for those that play at random. A Teacher,
/// `teacher` or `teacher-win`, may have its number of deals (at least 2) and
/// its margin after the name: `teacher:40` or `teacher:40:2`.
///
/// Careful and the Teachers may have [CarefulOptions] after a `+`, in any
/// order, each at most once: `end<T>` (T from 1 to 99) for
/// [CarefulOptions.endKnockAt] and `saved<W>` (W at least 1) for
/// [CarefulOptions.savedWeight]: `careful+end80+saved8`,
/// `teacher:640:2+saved16`.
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

Player Function(int seed)? _makerOf(String name) {
  final plus = name.indexOf('+');
  if (plus < 0) return _bots[name] ?? _teacherMaker(name);
  final bot = name.substring(0, plus);
  final options = _optionsOf(name.substring(plus + 1).split('+'));
  if (options == null) return null;
  if (bot == 'careful') return (_) => CarefulPlayer(options: options);
  return _teacherMaker(bot, options);
}

final _endOption = RegExp(r'^end([1-9][0-9]?)$');
final _savedOption = RegExp(r'^saved([1-9][0-9]*)$');

/// The options named by [parts], or null if one is unknown or repeated.
CarefulOptions? _optionsOf(List<String> parts) {
  int? end;
  int? saved;
  for (final part in parts) {
    if (_endOption.firstMatch(part) case final match?) {
      if (end != null) return null;
      end = int.parse(match[1]!);
    } else if (_savedOption.firstMatch(part) case final match?) {
      if (saved != null) return null;
      saved = int.tryParse(match[1]!);
      if (saved == null) return null;
    } else {
      return null;
    }
  }
  return CarefulOptions(endKnockAt: end, savedWeight: saved ?? 0);
}

Player Function(int seed)? _teacherMaker(
  String name, [
  CarefulOptions options = const CarefulOptions(),
]) {
  final parts = name.split(':');
  final goal = _teachers[parts.first];
  if (goal == null || parts.length > 3) return null;
  if (parts.length == 1) {
    return (seed) => TeacherPlayer(seed: seed, goal: goal, options: options);
  }
  final deals = int.tryParse(parts[1]);
  if (deals == null || deals < 2) return null;
  if (parts.length == 2) {
    return (seed) =>
        TeacherPlayer(seed: seed, deals: deals, goal: goal, options: options);
  }
  final margin = double.tryParse(parts[2]);
  // False for NaN too.
  if (margin == null || !(margin >= 0)) return null;
  return (seed) => TeacherPlayer(
    seed: seed,
    deals: deals,
    margin: margin,
    goal: goal,
    options: options,
  );
}
