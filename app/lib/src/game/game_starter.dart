import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

import '../device/device_services.dart';
import '../models/model_catalog.dart';
import '../models/model_store.dart';
import '../settings.dart';
import 'decision_log_file.dart';
import 'game_controller.dart';
import 'game_store.dart';
import 'human_player.dart';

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
    required this._games,
    required this._device,
    required this._settings,
    required this._bot,
    required this._newSeed,
    required this._onLoading,
  });

  final ModelStore _models;
  final GameStore _games;
  final DeviceServices _device;

  /// The settings as they are now.
  final Settings Function() _settings;

  /// Plays every Bot seat.
  final Player _bot;

  /// The seed of the next new game.
  final int Function() _newSeed;

  /// Called with each model as it starts to load, and with null when that
  /// load is over.
  final void Function(ModelInfo? model) _onLoading;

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

  /// A new game of the human against [opponent]; null is the Bot.
  Future<StartResult> startGame(ModelInfo? opponent) =>
      _start(['human', _saveName(opponent)], _newSeed(), _games);

  /// Goes on with [saved] where it was left.
  Future<StartResult> continueGame(SavedGame saved) =>
      _start(saved.players, saved.seed, _games, replay: saved.actions);

  /// A match of [first] against [second] to watch; null is the Bot. It is kept
  /// for Results once finished, but never replaces the game you can continue.
  Future<StartResult> startMatch(ModelInfo? first, ModelInfo? second) => _start(
    [_saveName(first), _saveName(second)],
    _newSeed(),
    FinishedOnlyGameStore(_games),
  );

  static String _saveName(ModelInfo? m) => m?.id ?? 'bot';

  static String _describe(SavedGame g, GameState s) {
    final ai = g.players.indexWhere((p) => p != 'human');
    final name = ai < 0 ? 'You' : playerLabel(g.players[ai]);
    final you = g.players.indexOf('human');
    final yours = you < 0 ? '' : ' · you ${s.scores[you]}';
    final theirs = ai < 0 ? '' : ', $name ${s.scores[ai]}';
    return 'Hand ${s.handNo} vs $name$yours$theirs';
  }

  /// [players] by seat, named as in [SavedGame.players].
  Future<StartResult> _start(
    List<String> players,
    int seed,
    GameStore store, {
    List<String> replay = const [],
  }) async {
    final ids = {
      for (final p in players)
        if (p != 'human' && p != 'bot') p,
    };
    final installed = ids.isEmpty
        ? const <String>{}
        : await _models.installed();
    final models = <ModelInfo>[];
    for (final id in ids) {
      final m = modelById(id);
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
    final seats = [for (final p in players) _seat(p, seed, clients)];
    final docs = await _device.documents();
    final gameId = '$seed';
    final log = decisionLogFile(docs, gameId: gameId);
    return GameReady(
      GameController(
        seats: seats,
        seed: seed,
        store: store,
        replay: replay,
        reasons: replay.isEmpty
            ? const {}
            : await readReasons(docs, gameId: gameId),
        onDecision: log.onDecision,
        onGameEnd: (record) => log.onGameEnd(record, [
          for (final s in seats) s.kind == 'llm' ? 'local_llm' : s.kind,
        ]),
      ),
    );
  }

  SeatInfo _seat(String player, int seed, Map<String, LlmClient> clients) =>
      switch (player) {
        'human' => SeatInfo(name: 'You', kind: 'human', player: HumanPlayer()),
        'bot' => SeatInfo(name: 'Bot', kind: 'bot', player: _bot),
        _ => SeatInfo(
          name: player,
          kind: 'llm',
          player: LlmPlayer(
            client: clients[player]!,
            mode: _settings().mode,
            gameSeed: seed,
          ),
        ),
      };
}
