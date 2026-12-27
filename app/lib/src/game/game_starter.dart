import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

import '../models/model_catalog.dart';
import '../models/model_store.dart';
import '../models/opponent.dart';
import '../models/participant.dart';
import '../settings.dart';
import 'decision_log_store.dart';
import 'game_controller.dart';
import 'game_steps.dart';
import 'game_store.dart';
import 'human_player.dart';
import 'pacing.dart';

/// What [GameStarter.loadSaved] found.
sealed class SavedGameStatus {
  const SavedGameStatus();
}

class NoSavedGame extends SavedGameStatus {
  const NoSavedGame();
}

class ContinuableGame extends SavedGameStatus {
  const ContinuableGame(this.game, this.detail);

  final SavedGame game;

  /// Hand, opponent and scores, for Home.
  final String detail;
}

/// The saved game no longer replays; it was removed from the store.
class BrokenSavedGame extends SavedGameStatus {
  const BrokenSavedGame();
}

/// What starting a game gave.
sealed class StartResult {
  const StartResult();
}

/// The game is ready to play; whoever gets [controller] disposes it.
class GameReady extends StartResult {
  const GameReady(this.controller);

  final GameController controller;
}

/// The model [id] is not on this phone, or no longer in the catalog.
class ModelNotInstalled extends StartResult {
  const ModelNotInstalled(this.id);

  final String id;
}

class ModelLoadFailed extends StartResult {
  const ModelLoadFailed(this.model, this.error);

  final ModelInfo model;
  final Object error;
}

/// Starts games: loads the models, seats the players and connects the store
/// and the decision log.
///
/// A game's seed is also the seed of its [LlmPlayer]s and, being saved, its id
/// in the decision log, so a continued game keeps its id.
class GameStarter {
  GameStarter({
    required this._models,
    required this._catalog,
    required this._games,
    required this._log,
    required this._settings,
    required this._newSeed,
    required this._onLoading,
    this._pacing = const TimedPacing(),
  });

  final ModelStore _models;

  /// The models that can play, by id.
  final ModelCatalog _catalog;
  final GameStore _games;
  final DecisionLogStore _log;

  /// The settings as they are now.
  final Settings Function() _settings;

  /// The seed of the next new game.
  final int Function() _newSeed;

  /// Called with each model as it starts to load, and with null when that
  /// load is over.
  final void Function(ModelInfo? model) _onLoading;

  /// How its games wait between bot moves.
  final Pacing _pacing;

  /// The game to continue, if any. One that no longer replays is removed.
  Future<SavedGameStatus> loadSaved() async {
    final saved = await _games.load();
    if (saved == null) return const NoSavedGame();
    final state = replayActions(saved.seed, saved.actions);
    if (state == null) {
      await _games.clear();
      return const BrokenSavedGame();
    }
    return ContinuableGame(saved, _describe(saved, state));
  }

  /// A new game of the human against [opponent].
  Future<StartResult> startGame(Opponent opponent) =>
      _start([Participant.human, Participant.of(opponent)], _newSeed(), _games);

  /// Goes on with [saved] where it was left.
  Future<StartResult> continueGame(SavedGame saved) =>
      _start(_participants(saved), saved.seed, _games, replay: saved.actions);

  /// A match of [first] against [second] to watch. It is kept for Results
  /// once finished, but never replaces the game you can continue.
  Future<StartResult> startMatch(Opponent first, Opponent second) => _start(
    [Participant.of(first), Participant.of(second)],
    _newSeed(),
    FinishedOnlyGameStore(_games),
  );

  /// Who plays [g], by seat.
  List<Participant> _participants(SavedGame g) => [
    for (final id in g.players) Participant.fromId(id, _catalog),
  ];

  String _describe(SavedGame g, GameState s) {
    final players = _participants(g);
    final ai = players.indexWhere((p) => !p.isHuman);
    final name = (ai < 0 ? Participant.human : players[ai]).label;
    final you = players.indexWhere((p) => p.isHuman);
    final yours = you < 0 ? '' : ' · you ${s.scores[you]}';
    final theirs = ai < 0 ? '' : ', $name ${s.scores[ai]}';
    return 'Hand ${s.handNo} vs $name$yours$theirs';
  }

  /// [players] by seat.
  Future<StartResult> _start(
    List<Participant> players,
    int seed,
    GameStore store, {
    List<String> replay = const [],
  }) async {
    final wanted = {
      for (final p in players)
        if (p is ModelParticipant) p.id: p.model,
    };
    final installed = wanted.isEmpty
        ? const <String>{}
        : await _models.installed(_catalog.models);
    final models = <ModelInfo>[];
    for (final MapEntry(key: id, value: m) in wanted.entries) {
      if (m == null || !installed.contains(id)) return ModelNotInstalled(id);
      models.add(m);
    }
    final clients = <String, LlmClient>{};
    for (final m in models) {
      _onLoading(m);
      try {
        clients[m.id] = await _models.open(m, alongside: {...clients.keys});
      } on Object catch (e) {
        return ModelLoadFailed(m, e);
      } finally {
        _onLoading(null);
      }
    }
    final seats = [
      for (final p in players)
        SeatInfo(participant: p, player: _player(p, seed, clients)),
    ];
    final gameId = '$seed';
    final log = _log.ofGame(gameId);
    return GameReady(
      GameController(
        seats: seats,
        seed: seed,
        store: store,
        replay: replay,
        reasons: replay.isEmpty
            ? const {}
            : reasonsByMove(await _log.decisions(gameId)),
        onDecision: log.onDecision,
        onGameEnd: (record) => log.onGameEnd(
          record,
          [for (final p in players) p.logType],
          networks: [for (final p in players) p.network],
        ),
        pacing: _pacing,
      ),
    );
  }

  /// What decides [p]'s moves; a model's client is in [clients] by its id.
  Player _player(Participant p, int seed, Map<String, LlmClient> clients) =>
      switch (p) {
        HumanParticipant() => HumanPlayer(),
        BotParticipant(:final bot) => bot.newPlayer(),
        ModelParticipant(:final id, :final model) => LlmPlayer(
          client: clients[id]!,
          mode: model!.mode ?? _settings().mode,
          withRules: model.withRules,
          gameSeed: seed,
        ),
      };
}
