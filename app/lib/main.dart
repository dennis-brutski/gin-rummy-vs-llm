import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:material_ui/material_ui.dart';

import 'src/device/added_models_file.dart';
import 'src/device/device_services.dart';
import 'src/device/llamadart_models.dart';
import 'src/device/local_models_folder.dart';
import 'src/device/shared_wakelock.dart';
import 'src/game/game_controller.dart';
import 'src/game/game_starter.dart';
import 'src/game/game_store.dart';
import 'src/game/pacing.dart';
import 'src/models/hugging_face.dart';
import 'src/models/model_catalog.dart';
import 'src/models/model_downloads.dart';
import 'src/models/model_store.dart';
import 'src/models/opponent.dart';
import 'src/settings.dart';
import 'src/ui/game_flow.dart';
import 'src/ui/home_screen.dart';
import 'src/ui/match_setup.dart';
import 'src/ui/models_screen.dart';
import 'src/ui/results_screen.dart';
import 'src/ui/spectator_screen.dart';
import 'src/ui/table_screen.dart';
import 'src/ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final device = PlatformDeviceServices();
  final docs = await device.documents();
  runApp(
    GinApp(
      models: LlamadartModelStore(),
      games: FileGameStore(docs),
      device: device,
    ),
  );
}

/// The app: Home, games against a built-in bot or an on-device model, Models.
///
/// [settings] defaults to `settings.json` in [device]'s documents folder.
/// [bot] replaces the Greedy bot's player, and no other bot's; [seed] fixes the
/// deal of every new game (default random); [pacing] is how games wait between
/// bot moves (default real time). All three are for tests.
class GinApp extends StatefulWidget {
  const GinApp({
    super.key,
    required this.models,
    required this.games,
    required this.device,
    this.settings,
    this.bot,
    this.seed,
    this.pacing = const TimedPacing(),
  });

  final ModelStore models;
  final GameStore games;
  final DeviceServices device;
  final Settings? settings;
  final Player? bot;
  final int? seed;
  final Pacing pacing;

  @override
  State<GinApp> createState() => _GinAppState();
}

class _GinAppState extends State<GinApp> {
  final _nav = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  /// Home's place under the navigator, where the opponent picker opens.
  final _home = GlobalKey();
  late Settings _settings = widget.settings ?? Settings();

  /// Shared by the open game and the downloads: the screen sleeps only when
  /// neither needs it.
  late final _device = SharedWakelock(widget.device);
  /// The built-in models, those added, from `added_models.json`, and those
  /// put in the local models folder.
  late final _catalog = ModelCatalog(
    file: DocumentsAddedModelsFile(widget.device),
    local: FolderLocalModels(externalModelsFolder),
  );
  late final _downloads = ModelDownloads(
    store: widget.models,
    catalog: _catalog,
    device: _device,
  );
  /// Where the Models screen looks up models to add.
  final _hf = HttpHuggingFace();
  late final _starter = GameStarter(
    models: widget.models,
    catalog: _catalog,
    games: widget.games,
    device: _device,
    settings: () => _settings,
    bot: widget.bot,
    newSeed: () => widget.seed ?? Random().nextInt(1 << 31),
    onLoading: (m) => _setBusy(m == null ? null : 'Loading ${m.label}…'),
    pacing: widget.pacing,
  );

  /// The game Home offers to continue.
  ContinuableGame? _saved;
  String? _busy;

  /// [_busy] for the match setup, which is pushed once and so does not
  /// rebuild with this state.
  final _busyNote = ValueNotifier<String?>(null);

  /// True from a New game or Continue tap until its game is left; further
  /// taps meanwhile are ignored, so a model is never loaded twice.
  bool _starting = false;

  /// Set by the table's `New game`: Home asks for the opponent once the
  /// table is left.
  bool _pickNext = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadModels());
    unawaited(_loadSaved());
    if (widget.settings == null) unawaited(_loadSettings());
  }

  /// Reads the added models, then which models are installed.
  Future<void> _loadModels() async {
    await _catalog.load();
    await _downloads.refresh();
  }

  Future<void> _loadSettings() async {
    final docs = await widget.device.documents();
    if (!mounted) return;
    setState(
      () => _settings = Settings.load(File('${docs.path}/settings.json')),
    );
  }

  Future<void> _loadSaved() async {
    final status = await _starter.loadSaved();
    if (!mounted) return;
    if (status is BrokenSavedGame) {
      _showMessage('The saved game no longer replays and was dropped');
    }
    setState(() => _saved = status is ContinuableGame ? status : null);
  }

  void _showMessage(String text) =>
      _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));

  void _setBusy(String? busy) {
    if (!mounted) return;
    setState(() => _busy = busy);
    _busyNote.value = busy;
  }

  @override
  void dispose() {
    _busyNote.dispose();
    _catalog.dispose();
    super.dispose();
  }

  /// Opens the game [result] holds on the screen [build] makes and waits until
  /// it is left; [replace] puts it in place of the screen on top. Without a
  /// game, tells the player why. Returns whether a game was opened.
  Future<bool> _openGame(
    StartResult result,
    Widget Function(GameController controller) build, {
    bool replace = false,
  }) async {
    final GameController controller;
    switch (result) {
      case GameReady():
        controller = result.controller;
      case ModelNotInstalled():
        _openModels();
        return false;
      case ModelLoadFailed(:final model, :final error):
        _showMessage('Could not load ${model.label}: $error');
        return false;
    }
    final nav = _nav.currentState;
    if (nav == null || !mounted) {
      controller.dispose();
      return false;
    }
    final route = MaterialPageRoute<void>(builder: (_) => build(controller));
    unawaited(_device.keepAwake(true));
    await (replace ? nav.pushReplacement(route) : nav.push(route));
    unawaited(_device.keepAwake(false));
    return true;
  }

  /// Plays the game of [result] on the table.
  Future<void> _play(StartResult result) async {
    final opened = await _openGame(
      result,
      (controller) => GameFlow(
        controller: controller,
        catalog: _catalog,
        screen: TableScreen(
          controller: controller,
          catalog: _catalog,
          showReasoningLive: _settings.showReasoningLive,
          mode: _settings.mode,
          onNewGame: () => _pickNext = true,
        ),
      ),
    );
    if (opened) await _loadSaved();
  }

  /// Runs [start] unless another start is still under way.
  Future<void> _once(Future<void> Function() start) async {
    if (_starting) return;
    _starting = true;
    try {
      await start();
    } finally {
      _starting = false;
    }
    if (_pickNext) {
      _pickNext = false;
      _pickOpponent();
    }
  }

  /// Opens Home's opponent picker, as its `New game` does.
  void _pickOpponent() {
    final home = _home.currentContext;
    if (home == null || !mounted) return;
    unawaited(
      pickOpponent(
        home,
        downloads: _downloads,
        catalog: _catalog,
        mode: _settings.mode,
        onPlay: _playNew,
        onModels: _openModels,
      ),
    );
  }

  /// Starts a game against [opponent].
  void _playNew(Opponent opponent) =>
      _once(() async => _play(await _starter.startGame(opponent)));

  void _continue() => _once(() async {
    final saved = _saved;
    if (saved != null) await _play(await _starter.continueGame(saved.game));
  });

  void _watch() {
    unawaited(
      _nav.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => ValueListenableBuilder(
            valueListenable: _busyNote,
            builder: (_, busy, _) => MatchSetup(
              downloads: _downloads,
              catalog: _catalog,
              mode: _settings.mode,
              onStart: _startMatch,
              onModels: _openModels,
              busy: busy,
            ),
          ),
        ),
      ),
    );
  }

  /// Plays [first] against [second] on the spectator screen, in place of the
  /// match setup.
  void _startMatch(Opponent first, Opponent second) => _once(
    () async => _openGame(
      await _starter.startMatch(first, second),
      (controller) => GameFlow(
        controller: controller,
        catalog: _catalog,
        autoContinue: const Duration(seconds: 3),
        screen: SpectatorScreen(controller: controller, catalog: _catalog),
      ),
      replace: true,
    ),
  );

  void _openModels() {
    unawaited(_downloads.refresh());
    unawaited(
      _nav.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => ModelsScreen(
            downloads: _downloads,
            catalog: _catalog,
            hf: _hf,
          ),
        ),
      ),
    );
  }

  void _openResults() {
    unawaited(
      _nav.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => ResultsScreen(
            games: widget.games,
            device: _device,
            catalog: _catalog,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gin Rummy vs Local AI',
      navigatorKey: _nav,
      scaffoldMessengerKey: _messenger,
      theme: buildTheme(),
      themeMode: ThemeMode.dark,
      home: HomeScreen(
        key: _home,
        downloads: _downloads,
        catalog: _catalog,
        settings: _settings,
        onPlay: _playNew,
        onModels: _openModels,
        onResults: _openResults,
        onWatch: _watch,
        continueDetail: _saved?.detail,
        onContinue: _continue,
        busy: _busy,
      ),
    );
  }
}
