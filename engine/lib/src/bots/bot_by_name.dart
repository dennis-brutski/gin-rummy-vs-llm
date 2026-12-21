import '../careful_options.dart';
import '../hand_guess.dart';
import '../player.dart';
import 'careful_player.dart';
import 'greedy_player.dart';
import 'net_player.dart';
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
  for (final name in botNames) name == 'careful' ? '$name$_optionsHelp' : name,
  for (final name in _teachers.keys) '$name[:deals[:margin]]$_optionsHelp',
  '$_net<weights.json>',
].join(', ');

const _guess = '+guess:';
const _safeKnock = '+safeknock';
final _guesses = <String, NetWeights>{};

NetWeights _guessWeights(String path) => _guesses.putIfAbsent(
  path,
  () => NetWeights.load(path, inputs: guessInputs, outputs: guessOutputs),
);

/// The start of the name of a [NetPlayer]; the path of its weights follows.
const String _net = 'net:';

/// Whether [botByName] knows [name]. For a [NetPlayer], whether its weights
/// load.
bool isBotName(String name) {
  if (name.contains(_guess) || name.endsWith(_safeKnock)) {
    try {
      botByName(name, 0);
      return true;
    } on ArgumentError {
      return false;
    }
  }
  if (name.startsWith(_net)) {
    try {
      NetPlayer(name.substring(_net.length));
      return true;
    } on ArgumentError {
      return false;
    }
  }
  return _makerOf(name) != null;
}

/// The bot called [name]; [seed] is for those that play at random. A Teacher,
/// `teacher` or `teacher-win`, may have its number of deals (at least 2) and
/// its margin after the name: `teacher:40` or `teacher:40:2`.
///
/// Careful and the Teachers may have [CarefulOptions] after a `+`, in any
/// order, each at most once: `end<T>` (T from 1 to 99) for
/// [CarefulOptions.endKnockAt] and `saved<W>` (W at least 1) for
/// [CarefulOptions.savedWeight]: `careful+end80+saved8`,
/// `teacher:640:2+saved16`. They are read from the end of the name, so a
/// margin may still contain a `+`: `teacher:40:1e+2+end80`.
///
/// `net:<path>` is a [NetPlayer] with the weights at that path.
///
/// Throws an [ArgumentError] for any other name, or weights that don't load.
Player botByName(String name, int seed) {
  // SPIKE: `<teacher>+safeknock`, a Teacher that knocks when the win chance
  // says so (see TeacherPlayer.safeKnock).
  if (name.endsWith(_safeKnock)) {
    final teacher = botByName(
      name.substring(0, name.length - _safeKnock.length),
      seed,
    );
    if (teacher is! TeacherPlayer) {
      throw ArgumentError.value(name, 'name', 'only a Teacher can safeknock');
    }
    return teacher..safeKnock = true;
  }
  // SPIKE: `<teacher>+guess:<weights.json>`, a Teacher that deals by a guess.
  final at = name.indexOf(_guess);
  if (at > 0 && name.startsWith(_net)) {
    try {
      return NetPlayer(
        name.substring(_net.length, at),
        guess: _guessWeights(name.substring(at + _guess.length)),
      );
    } on ArgumentError catch (e) {
      throw ArgumentError.value(name, 'name', 'no such bot: ${e.message}');
    }
  }
  if (at > 0) {
    final teacher = botByName(name.substring(0, at), seed);
    if (teacher is! TeacherPlayer) {
      throw ArgumentError.value(name, 'name', 'only a Teacher can guess');
    }
    return teacher..guess = _guessWeights(name.substring(at + _guess.length));
  }
  if (name.startsWith(_net)) {
    try {
      return NetPlayer(name.substring(_net.length));
    } on ArgumentError catch (e) {
      throw ArgumentError.value(name, 'name', 'no such bot: ${e.message}');
    }
  }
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

/// Takes the options from the end of [name], one `+part` at a time while the
/// part is an option, so that a Teacher's margin may still contain a `+`
/// (`teacher:40:1e+2+end80`). What is left must be a bot by itself.
Player Function(int seed)? _makerOf(String name) {
  int? end;
  int? saved;
  var bot = name;
  while (true) {
    final plus = bot.lastIndexOf('+');
    if (plus < 0) break;
    final part = bot.substring(plus + 1);
    if (_endOption.firstMatch(part) case final match?) {
      if (end != null) return null;
      end = int.parse(match[1]!);
    } else if (_savedOption.firstMatch(part) case final match?) {
      if (saved != null) return null;
      saved = int.tryParse(match[1]!);
      if (saved == null) return null;
    } else {
      break;
    }
    bot = bot.substring(0, plus);
  }
  if (end == null && saved == null) return _bots[name] ?? _teacherMaker(name);
  final options = CarefulOptions(endKnockAt: end, savedWeight: saved ?? 0);
  if (bot == 'careful') return (_) => CarefulPlayer(options: options);
  return _teacherMaker(bot, options);
}

final _endOption = RegExp(r'^end([1-9][0-9]?)$');
final _savedOption = RegExp(r'^saved([1-9][0-9]*)$');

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
