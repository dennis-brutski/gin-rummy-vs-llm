import 'dart:async';
import 'dart:io';

import 'package:gin_llm/gin_llm.dart' show DecisionOutcome, LoggedDecision;
import 'package:material_ui/material_ui.dart';

import 'src/app_session.dart';
import 'src/device/added_models_file.dart';
import 'src/device/device_services.dart';
import 'src/device/llamadart_models.dart';
import 'src/device/local_models_folder.dart';
import 'src/game/decision_log_file.dart';
import 'src/game/game_controller.dart';
import 'src/game/game_starter.dart';
import 'src/game/game_store.dart';
import 'src/game/hand_reviewer.dart';
import 'src/game/review_isolate.dart';
import 'src/game/review_store.dart';
import 'src/models/bot_catalog.dart';
import 'src/models/hugging_face.dart';
import 'src/models/net_asset.dart';
import 'src/models/opponent.dart';
import 'src/settings.dart';
import 'src/ui/game_flow.dart';
import 'src/ui/game_review_screen.dart';
import 'src/ui/hand_result_screen.dart';
import 'src/ui/home_screen.dart';
import 'src/ui/match_setup.dart';
import 'src/ui/models_screen.dart';
import 'src/ui/replay_screen.dart';
import 'src/ui/results_screen.dart';
import 'src/ui/spectator_screen.dart';
import 'src/ui/table_screen.dart';
import 'src/ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final device = PlatformDeviceServices();
  runApp(
    await GinApp.onPhone(
      device,
      documents: await device.documents(),
      logs: externalLogsFolder,
    ),
  );
}

/// The app: Home, games against a built-in bot or an on-device model, Models.
/// Shows what [session] gives as screens and messages.
class GinApp extends StatefulWidget {
  const GinApp({super.key, required this.session});

  /// The app over the phone's own models and network. Keeps the games and
  /// the decision log in the folder [logs] gives, and the rest in [device]'s
  /// [documents] folder; the games too when there is no [logs] folder. Loads
  /// the Level 1 bot's weights, which the bot needs before it is created.
  static Future<GinApp> onPhone(
    DeviceServices device, {
    required Directory documents,
    required Future<Directory?> Function() logs,
  }) async {
    await NetAsset.net512.load();
    final gameFiles = await _created(logs) ?? documents;
    final cores = searchCores(Platform.numberOfProcessors);
    return GinApp(
      session: AppSession(
        models: LlamadartModelStore(),
        games: FileGameStore(gameFiles),
        log: FileDecisionLog(gameFiles, share: device.share),
        addedModels: DocumentsAddedModelsFile(device),
        localModels: FolderLocalModels(externalModelsFolder),
        hf: HttpHuggingFace(),
        wakelock: device,
        settings: Settings.load(File('${documents.path}/settings.json')),
        reviewer: HandReviewer(
          store: FileReviewStore(gameFiles),
          newRun: () => ReviewIsolate(
            net: NetAsset.net1024,
            dealing: NetAsset.handDeal,
            cores: cores,
          ),
          batch: cores,
        ),
      ),
    );
  }

  /// The folder [folder] gives, created if missing; null when there is none
  /// or it cannot be found or created.
  static Future<Directory?> _created(
    Future<Directory?> Function() folder,
  ) async {
    try {
      return (await folder())?..createSync(recursive: true);
    } on Object {
      return null;
    }
  }

  /// Disposed with the app.
  final AppSession session;

  @override
  State<GinApp> createState() => _GinAppState();
}

class _GinAppState extends State<GinApp> {
  final _nav = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  /// Home's place under the navigator, where the opponent picker opens.
  final _home = GlobalKey();
  late final _session = widget.session;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final saved = await _session.load();
    if (saved is BrokenSavedGame) _tellGameDropped();
  }

  void _tellGameDropped() =>
      _showMessage('The saved game no longer replays and was dropped');

  void _showMessage(String text) =>
      _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  /// Opens the game [result] holds on [screen] and waits until it is left;
  /// [replace] puts it in place of the screen on top. Without a game, tells
  /// the player why.
  Future<void> _openGame(
    StartResult? result,
    Widget Function(GameController controller) screen, {
    Duration? autoContinue,
    bool replace = false,
  }) async {
    final GameController controller;
    switch (result) {
      case null:
        return;
      case GameReady():
        controller = result.controller;
      case ModelNotInstalled():
        return _openModels();
      case ModelLoadFailed(:final model, :final error):
        return _showMessage('Could not load ${model.label}: $error');
    }
    final nav = _nav.currentState;
    if (nav == null) {
      controller.dispose();
      await _session.leave();
      return;
    }
    final route = MaterialPageRoute<void>(
      builder: (_) => GameFlow(
        controller: controller,
        autoContinue: autoContinue,
        screen: screen(controller),
        handResult: (onNext, onHome) => HandResultScreen(
          controller: controller,
          reviewer: _session.reviewer,
          onShow: (game, step) => _openReplay(controller, game, step),
          onReviewGame: (game) => _openGameReview(controller, game),
          onNext: onNext,
          onHome: onHome,
        ),
      ),
    );
    await (replace ? nav.pushReplacement(route) : nav.push(route));
    final after = await _session.leave();
    if (after.savedGameDropped) _tellGameDropped();
    if (after.pickNextOpponent) _pickOpponent();
  }

  /// Opens the replay of [game], the open game so far, at [step].
  void _openReplay(GameController controller, SavedGame game, int step) =>
      _open(
        () => ReplayScreen(
          game: game,
          startAt: step,
          catalog: _session.catalog,
          reviewer: _session.reviewer,
          decisions: _decisions(controller),
        ),
      );

  /// Opens the review of [game], which has just ended on [controller].
  void _openGameReview(GameController controller, SavedGame game) => _open(
    () => GameReviewScreen(
      game: game,
      decisions: _decisions(controller),
      catalog: _session.catalog,
      reviewer: _session.reviewer,
      games: _session.games,
    ),
  );

  /// The models' decisions in the open game, with their reasons. From
  /// [controller], as the log may still be written.
  static List<LoggedDecision> _decisions(GameController controller) => [
    for (final s in controller.steps)
      if ((s.before, s.decision) case (final before?, final decision?))
        LoggedDecision(
          gameId: '${controller.state.seed}',
          seat: before.turn,
          handNo: before.handNo,
          turn: before.history.length,
          reason: decision.reason,
          outcome: DecisionOutcome.of(decision),
        ),
  ];

  Widget _table(GameController controller) => TableScreen(
    controller: controller,
    settings: _session.settings,
    reviewer: _session.reviewer,
    onNewGame: _session.pickNextOpponent,
  );

  /// Opens Home's opponent picker, as its `New game` does.
  void _pickOpponent() {
    final home = _home.currentContext;
    if (home == null || !mounted) return;
    unawaited(
      pickOpponent(
        home,
        roster: _session.roster,
        onPlay: _playNew,
        onModels: _openModels,
      ),
    );
  }

  Future<void> _playNew(Opponent opponent) async =>
      _openGame(await _session.playNew(opponent), _table);

  Future<void> _continue() async =>
      _openGame(await _session.continueGame(), _table);

  /// Plays [first] against [second] on the spectator screen, in place of the
  /// match setup.
  Future<void> _startMatch(Opponent first, Opponent second) async => _openGame(
    await _session.watch(first, second),
    (controller) => SpectatorScreen(controller: controller),
    autoContinue: const Duration(seconds: 3),
    replace: true,
  );

  void _open(Widget Function() screen) => unawaited(
    _nav.currentState?.push(MaterialPageRoute<void>(builder: (_) => screen())),
  );

  void _openMatchSetup() => _open(
    () => ListenableBuilder(
      listenable: _session,
      builder: (_, _) => MatchSetup(
        roster: _session.roster,
        onStart: _startMatch,
        busy: _session.busy,
      ),
    ),
  );

  void _openModels() {
    unawaited(_session.downloads.refresh());
    _open(
      () => ModelsScreen(
        downloads: _session.downloads,
        catalog: _session.catalog,
        hf: _session.hf,
      ),
    );
  }

  void _openResults() => _open(
    () => ResultsScreen(
      games: _session.games,
      log: _session.log,
      catalog: _session.catalog,
      reviewer: _session.reviewer,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gin Rummy vs Local AI',
      navigatorKey: _nav,
      scaffoldMessengerKey: _messenger,
      theme: buildTheme(),
      themeMode: ThemeMode.dark,
      home: ListenableBuilder(
        listenable: _session,
        builder: (_, _) => HomeScreen(
          key: _home,
          roster: _session.roster,
          settings: _session.settings,
          onPlay: _playNew,
          onModels: _openModels,
          onResults: _openResults,
          onWatch: _openMatchSetup,
          continueDetail: _session.saved?.detail,
          onContinue: _continue,
          busy: _session.busy,
        ),
      ),
    );
  }
}
