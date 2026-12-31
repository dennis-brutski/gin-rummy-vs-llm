import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'device/device_services.dart';
import 'device/shared_wakelock.dart';
import 'game/decision_log_store.dart';
import 'game/game_controller.dart';
import 'game/game_starter.dart';
import 'game/game_store.dart';
import 'game/hand_reviewer.dart';
import 'game/pacing.dart';
import 'models/hugging_face.dart';
import 'models/model_catalog.dart';
import 'models/model_downloads.dart';
import 'models/model_store.dart';
import 'models/opponent.dart';
import 'models/opponent_roster.dart';
import 'settings.dart';

/// What [AppSession.leave] leaves for the app to do.
typedef AfterGame = ({
  /// The saved game no longer replayed and was dropped.
  bool savedGameDropped,

  /// The player asked for a new game on the table.
  bool pickNextOpponent,
});

/// The app's rules, without its screens: one game at a time, the saved game
/// to continue, and what comes after a game. Tells its listeners when [saved]
/// or [busy] changes.
class AppSession extends ChangeNotifier {
  /// [newSeed] gives the deal of each new game, random by default; [pacing] is
  /// how games wait between bot moves, real time by default; [builtInModels]
  /// are the models that need not be added, by default the app's own list.
  AppSession({
    required ModelStore models,
    required this.games,
    required this.log,
    required AddedModelsFile addedModels,
    required LocalModels localModels,
    required this.hf,
    required Wakelock wakelock,
    required this.settings,
    required this.reviewer,
    int Function()? newSeed,
    Pacing pacing = const TimedPacing(),
    List<ModelInfo> builtInModels = modelCatalog,
  }) : catalog = ModelCatalog(
         file: addedModels,
         local: localModels,
         builtIn: builtInModels,
       ),
       _wakelock = SharedWakelock(wakelock) {
    downloads = ModelDownloads(
      store: models,
      catalog: catalog,
      device: _wakelock,
    );
    roster = OpponentRoster(
      downloads: downloads,
      catalog: catalog,
      mode: () => settings.mode,
    );
    _starter = GameStarter(
      models: models,
      catalog: catalog,
      games: games,
      log: log,
      settings: () => settings,
      newSeed: newSeed ?? () => Random().nextInt(1 << 31),
      onLoading: (m) {
        _busy = m == null ? null : 'Loading ${m.label}…';
        _holdReviews(_loading, m != null);
        _changed();
      },
      pacing: pacing,
    );
  }

  final GameStore games;
  final DecisionLogStore log;

  /// Where the Models screen looks up models to add.
  final HuggingFace hf;
  final Settings settings;

  /// Reviews the hands of games with a human as they end. Disposed with the
  /// session.
  final HandReviewer reviewer;

  /// The built-in models, those added, and those in the local models folder.
  final ModelCatalog catalog;
  late final ModelDownloads downloads;

  /// Who can be picked to play.
  late final OpponentRoster roster;
  late final GameStarter _starter;

  /// Shared by the open game and the downloads: the screen sleeps only when
  /// neither needs it.
  final SharedWakelock _wakelock;

  ContinuableGame? _saved;
  String? _busy;

  /// True from a start until it fails or its game is left; further starts
  /// meanwhile are ignored, so a model is never loaded twice.
  bool _starting = false;

  /// The open game, from its start until it is left. Whoever shows it disposes
  /// it.
  GameController? _controller;

  /// Hold [reviewer] while a model loads and while a bot thinks.
  final _loading = Object();
  final _thinking = Object();

  /// How many of the open game's steps [_followGame] has seen.
  int _seenSteps = 0;

  /// The latest hand in which a bot's moves were shown at one of the player's
  /// moves, by its game's seed and its number. Kept when a game is left, as it
  /// may be continued.
  (int, int)? _tipsIn;

  /// Whether the open game is only watched, so the saved game stays.
  bool _watching = false;
  bool _pickNext = false;
  bool _disposed = false;

  /// The game Home offers to continue.
  ContinuableGame? get saved => _saved;

  /// What the app is busy with (loading a model).
  String? get busy => _busy;

  /// Reads the saved game and, without waiting for them, the models.
  Future<SavedGameStatus> load() {
    unawaited(_loadModels());
    return _loadSaved();
  }

  /// Reads the added models, then which models are installed.
  Future<void> _loadModels() async {
    await catalog.load();
    await downloads.refresh();
  }

  Future<SavedGameStatus> _loadSaved() async {
    final status = await _starter.loadSaved();
    _saved = status is ContinuableGame ? status : null;
    _changed();
    return status;
  }

  /// Starts a game against [opponent]. Null, as for every start, when another
  /// start or its game is still under way. Call [leave] when a game it gave is
  /// left.
  Future<StartResult?> playNew(Opponent opponent) =>
      _start(() => _starter.startGame(opponent));

  /// Goes on with [saved]; null also when there is none.
  Future<StartResult?> continueGame() async {
    final saved = _saved;
    if (saved == null) return null;
    return _start(() => _starter.continueGame(saved.game));
  }

  /// Starts a match of [first] against [second] to watch.
  Future<StartResult?> watch(Opponent first, Opponent second) =>
      _start(() => _starter.startMatch(first, second), watching: true);

  Future<StartResult?> _start(
    Future<StartResult> Function() start, {
    bool watching = false,
  }) async {
    if (_starting) return null;
    _starting = true;
    StartResult? result;
    try {
      result = await start();
    } finally {
      if (result is! GameReady) _starting = false;
    }
    if (_disposed) {
      if (result is GameReady) result.controller.dispose();
      return null;
    }
    if (result is GameReady) {
      _controller = result.controller;
      _watching = watching;
      _seenSteps = result.controller.steps.length;
      result.controller.addListener(_followGame);
      _followGame();
      unawaited(_wakelock.keepAwake(true));
    }
    return result;
  }

  /// The opponent needs the processor while it thinks; a hand that is over is
  /// reviewed.
  void _followGame() {
    final game = _controller!;
    final you = game.humanSeat;
    final thinking = game.thinkingSeat;
    _holdReviews(_thinking, thinking != null && thinking != you);
    if (you == null) return;
    final s = game.state;
    final hand = (s.seed, s.handNo);
    if (settings.showNeuralMoves &&
        game.steps.skip(_seenSteps).any((step) => step.seat == you)) {
      _tipsIn = hand;
    }
    _seenSteps = game.steps.length;
    if (s.isHandOver && settings.reviewHands) {
      reviewer.add(game.saved, handNo: s.handNo, tips: _tipsIn == hand);
    }
  }

  void _holdReviews(Object by, bool hold) =>
      hold ? reviewer.hold(by) : reviewer.release(by);

  /// Asks for the next opponent once the open game is left.
  void pickNextOpponent() => _pickNext = true;

  /// The open game was left: the screen may sleep and the game is stopped.
  /// Once its last save is done, the saved game is read again and a new game
  /// can start.
  Future<AfterGame> leave() async {
    unawaited(_wakelock.keepAwake(false));
    final controller = _controller;
    _controller = null;
    controller?.removeListener(_followGame);
    _holdReviews(_thinking, false);
    var dropped = false;
    try {
      await controller?.stop();
      if (!_watching) dropped = await _loadSaved() is BrokenSavedGame;
    } finally {
      _starting = false;
    }
    final pickNext = _pickNext;
    _pickNext = false;
    return (savedGameDropped: dropped, pickNextOpponent: pickNext);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _controller?.removeListener(_followGame);
    reviewer.dispose();
    catalog.dispose();
    super.dispose();
  }
}
