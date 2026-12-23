import 'dart:convert';
import 'dart:io';

import 'package:gin_engine/gin_engine.dart';

/// A game as seed, players and the ids of every action taken, in order.
class SavedGame {
  SavedGame({
    required this.seed,
    required List<String> players,
    required List<String> actions,
  }) : players = List.unmodifiable(players),
       actions = List.unmodifiable(actions);

  factory SavedGame.fromJson(Map<String, Object?> json) => SavedGame(
    seed: json['seed'] as int,
    players: [for (final p in json['players'] as List) p as String],
    actions: [for (final a in json['actions'] as List) a as String],
  );

  final int seed;

  /// By seat: `human`, or the id of a built-in bot or a model.
  final List<String> players;
  final List<String> actions;

  Map<String, Object?> toJson() => {
    'seed': seed,
    'players': players,
    'actions': actions,
  };
}

/// Where the game in progress and the finished games are kept.
abstract interface class GameStore {
  Future<SavedGame?> load();
  Future<void> save(SavedGame g);
  Future<void> clear();
  Future<List<SavedGame>> finished();
  Future<void> addFinished(SavedGame g);
}

/// Passes finished games on to [inner] but keeps no game in progress, so a
/// watched match never replaces the game you can continue.
class FinishedOnlyGameStore implements GameStore {
  FinishedOnlyGameStore(this.inner);

  final GameStore inner;

  @override
  Future<SavedGame?> load() async => null;

  @override
  Future<void> save(SavedGame g) async {}

  @override
  Future<void> clear() async {}

  @override
  Future<List<SavedGame>> finished() => inner.finished();

  @override
  Future<void> addFinished(SavedGame g) => inner.addFinished(g);
}

/// Keeps everything in memory (tests).
class MemoryGameStore implements GameStore {
  SavedGame? _current;
  final _finished = <SavedGame>[];

  @override
  Future<SavedGame?> load() async => _current;

  @override
  Future<void> save(SavedGame g) async => _current = g;

  @override
  Future<void> clear() async => _current = null;

  @override
  Future<List<SavedGame>> finished() async => List.of(_finished);

  @override
  Future<void> addFinished(SavedGame g) async => _finished.add(g);
}

/// `current_game.json` and `finished_games.jsonl` in [dir].
class FileGameStore implements GameStore {
  FileGameStore(this.dir);

  final Directory dir;

  File get _current => File('${dir.path}/current_game.json');
  File get _finished => finishedFile(dir);

  /// The finished games' file in [dir], also shared by the log export.
  static File finishedFile(Directory dir) =>
      File('${dir.path}/finished_games.jsonl');

  @override
  Future<SavedGame?> load() async {
    if (!await _current.exists()) return null;
    try {
      final json = jsonDecode(await _current.readAsString());
      return SavedGame.fromJson(json as Map<String, Object?>);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> save(SavedGame g) async {
    await dir.create(recursive: true);
    // Write aside and rename, so a crash never leaves half a file.
    final tmp = File('${_current.path}.tmp');
    await tmp.writeAsString(jsonEncode(g.toJson()), flush: true);
    await tmp.rename(_current.path);
  }

  @override
  Future<void> clear() async {
    if (await _current.exists()) await _current.delete();
  }

  @override
  Future<List<SavedGame>> finished() async {
    if (!await _finished.exists()) return [];
    final games = <SavedGame>[];
    for (final line in await _finished.readAsLines()) {
      if (line.trim().isEmpty) continue;
      try {
        games.add(SavedGame.fromJson(jsonDecode(line) as Map<String, Object?>));
      } on Object {
        // Skip a damaged line; keep the rest.
      }
    }
    return games;
  }

  @override
  Future<void> addFinished(SavedGame g) async {
    await dir.create(recursive: true);
    await _finished.writeAsString(
      '${jsonEncode(g.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }
}

/// One step of a game: the deal of a hand ([action] null) or a move.
class ReplayStep {
  const ReplayStep({
    required this.state,
    this.before,
    this.action,
    this.decision,
  });

  /// The position after this step.
  final GameState state;

  /// The position the move was made in; null for a deal.
  final GameState? before;
  final Action? action;

  /// How [action] was chosen; null for a deal, or when it is not known.
  final Decision? decision;

  /// Who moved; null for a deal.
  int? get seat => before?.turn;
}

/// Every step of playing [ids] from [newGame]`(seed)`, dealing the next hand
/// whenever a hand is over and ids remain. Null if an id is not an action id
/// or not legal at its step ([isLegal]; the engine changed since the game was
/// saved).
///
/// [reasons] are the known reasons by hand number and turn (the moves made in
/// the hand before); a move listed there gets a [ReplayStep.decision], also
/// when its reason is null.
List<ReplayStep>? replaySteps(
  int seed,
  List<String> ids, {
  Map<(int, int), String?> reasons = const {},
}) {
  final steps = [ReplayStep(state: newGame(seed))];
  for (final id in ids) {
    if (steps.last.state.phase == Phase.handOver) {
      steps.add(ReplayStep(state: nextHand(steps.last.state)));
    }
    final before = steps.last.state;
    final Action action;
    try {
      action = actionFromId(id);
    } on FormatException {
      return null;
    }
    if (!isLegal(before, action)) return null;
    final move = (before.handNo, before.history.length);
    steps.add(
      ReplayStep(
        state: apply(before, action),
        before: before,
        action: action,
        decision: reasons.containsKey(move)
            ? Decision(action, reason: reasons[move])
            : null,
      ),
    );
  }
  return steps;
}

/// The draw that began [seat]'s latest turn in [steps]; null while that turn
/// is only a draw or a pass, or before the seat has moved. A deal has no seat,
/// so this never reaches back into an earlier hand.
Action? drawBeforeLastMove(List<ReplayStep> steps, int seat) {
  final last = steps.lastIndexWhere((s) => s.seat == seat);
  if (last < 1 || steps[last - 1].seat != seat) return null;
  final before = steps[last - 1].action;
  return switch (before) {
    DrawStock() || TakeDiscard() || TakeUpcard() => before,
    _ => null,
  };
}

/// The position after [replaySteps]; null if an id is not legal at its step.
GameState? replayActions(int seed, List<String> ids) =>
    replaySteps(seed, ids)?.last.state;
