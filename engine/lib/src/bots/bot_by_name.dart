import '../careful_options.dart';
import '../guess_layout.dart';
import '../net_weights.dart';
import '../player.dart';
import 'careful_player.dart';
import 'greedy_player.dart';
import 'net_player.dart';
import 'net_search_player.dart';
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
  '$_net<weights.json> or $_net<weights.bin>',
  '$_netSearch<weights>:<dealing weights>[:deals[:most deals]]',
].join(', ');

/// The start of the name of a [NetPlayer]; the path of its weights follows.
const String _net = 'net:';

/// The start of the name of a [NetSearchPlayer]; the paths of its weights
/// follow.
const String _netSearch = 'net-search:';

/// Whether [botByName] knows [name]. For a bot with a network, whether its
/// weights load.
bool isBotName(String name) {
  try {
    botByName(name, 0);
    return true;
  } on ArgumentError {
    return false;
  }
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
/// `net:<path>` is a [NetPlayer] with the weights at that path, in either
/// format of [NetWeights.load].
///
/// `net-search:<path>:<dealing path>` is a [NetSearchPlayer] on one core with
/// the weights at those paths, which may not contain a `:`. Its first and its
/// highest number of deals may follow: `net-search:a.bin:b.bin:60:960`.
///
/// Throws an [ArgumentError] for any other name, or weights that don't load.
Player botByName(String name, int seed) {
  try {
    if (name.startsWith(_net)) return NetPlayer(name.substring(_net.length));
    if (name.startsWith(_netSearch)) {
      return _netSearchPlayer(name.substring(_netSearch.length), seed);
    }
  } on ArgumentError catch (e) {
    throw ArgumentError.value(name, 'name', 'no such bot: ${e.message}');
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

/// The [NetSearchPlayer] with [settings], what follows [_netSearch] in its
/// name.
NetSearchPlayer _netSearchPlayer(String settings, int seed) {
  final parts = settings.split(':');
  if (parts.length < 2 || parts.length > 4) {
    throw ArgumentError(
      'needs two paths and at most two numbers, separated by ":"',
    );
  }
  int number(int part, int otherwise) => part < parts.length
      ? int.tryParse(parts[part]) ??
            (throw ArgumentError('"${parts[part]}" is not a number of deals'))
      : otherwise;
  return NetSearchPlayer(
    net: NetWeights.shared(parts[0]),
    dealing: NetWeights.shared(
      parts[1],
      inputs: dealInputs,
      outputs: dealOutputs,
    ),
    seed: seed,
    deals: number(2, NetSearchPlayer.defaultDeals),
    mostDeals: number(3, NetSearchPlayer.defaultMostDeals),
  );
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
