import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import 'src/device/device_services.dart';
import 'src/device/llamadart_models.dart';
import 'src/device/shared_wakelock.dart';
import 'src/game/decision_log_file.dart';
import 'src/game/game_controller.dart';
import 'src/game/game_store.dart';
import 'src/game/human_player.dart';
import 'src/models/model_catalog.dart';
import 'src/models/model_downloads.dart';
import 'src/models/model_store.dart';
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

/// The app: Home, games against the Bot or an on-device model, Models.
///
/// [settings] defaults to `settings.json` in [device]'s documents folder.
/// [bot] plays the Bot seat (default [GreedyPlayer]); [seed] fixes the deal
/// of every new game (default random). Both are for tests.
class GinApp extends StatefulWidget {
  const GinApp({
    super.key,
    required this.models,
    required this.games,
    required this.device,
    this.settings,
    this.bot,
    this.seed,
  });

  final ModelStore models;
  final GameStore games;
  final DeviceServices device;
  final Settings? settings;
  final Player? bot;
  final int? seed;

  @override
  State<GinApp> createState() => _GinAppState();
}

class _GinAppState extends State<GinApp> {
  final _nav = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late Settings _settings = widget.settings ?? Settings();

  /// Shared by the open game and the downloads: the screen sleeps only when
  /// neither needs it.
  late final _device = SharedWakelock(widget.device);
  late final _downloads = ModelDownloads(store: widget.models, device: _device);
  SavedGame? _saved;
  String? _savedDetail;
  String? _busy;

  /// [_busy] for the match setup, which is pushed once and so does not
  /// rebuild with this state.
  final _busyNote = ValueNotifier<String?>(null);

  /// True from a New game or Continue tap until its game is left; further
  /// taps meanwhile are ignored, so a model is never loaded twice.
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    unawaited(_downloads.refresh());
    unawaited(_loadSaved());
    if (widget.settings == null) unawaited(_loadSettings());
  }

  Future<void> _loadSettings() async {
    final docs = await widget.device.documents();
    if (!mounted) return;
    setState(
      () => _settings = Settings.load(File('${docs.path}/settings.json')),
    );
  }

  Future<void> _loadSaved() async {
    final saved = await widget.games.load();
    if (!mounted) return;
    final state = saved == null
        ? null
        : replayActions(saved.seed, saved.actions);
    if (saved != null && state == null) {
      await widget.games.clear();
      _messenger.currentState?.showSnackBar(
        const SnackBar(
          content: Text('The saved game no longer replays and was dropped'),
        ),
      );
    }
    if (!mounted) return;
    setState(() {
      _saved = state == null ? null : saved;
      _savedDetail = state == null ? null : _describe(saved!, state);
    });
  }

  String _describe(SavedGame g, GameState s) {
    final ai = g.players.indexWhere((p) => p != 'human');
    final name = ai < 0 ? 'You' : playerLabel(g.players[ai]);
    final you = g.players.indexOf('human');
    final yours = you < 0 ? '' : ' · you ${s.scores[you]}';
    final theirs = ai < 0 ? '' : ', $name ${s.scores[ai]}';
    return 'Hand ${s.handNo} vs $name$yours$theirs';
  }

  int _newSeed() => widget.seed ?? Random().nextInt(1 << 31);

  SeatInfo _humanSeat() =>
      SeatInfo(name: 'You', kind: 'human', player: HumanPlayer());

  SeatInfo _botSeat() =>
      SeatInfo(name: 'Bot', kind: 'bot', player: widget.bot ?? GreedyPlayer());

  /// An LLM seat for [m]. [opened] holds the models opened for the same match,
  /// by id: they stay loaded, and one of them is not loaded again.
  Future<SeatInfo?> _llmSeat(
    ModelInfo m,
    int seed, {
    Map<String, LlmClient>? opened,
  }) async {
    _setBusy('Loading ${m.label}…');
    try {
      final client =
          opened?[m.id] ??
          await widget.models.open(m, alongside: {...?opened?.keys});
      opened?[m.id] = client;
      return SeatInfo(
        name: m.id,
        kind: 'llm',
        player: LlmPlayer(client: client, mode: _settings.mode, gameSeed: seed),
      );
    } on Object catch (e) {
      _messenger.currentState?.showSnackBar(
        SnackBar(content: Text('Could not load ${m.label}: $e')),
      );
      return null;
    } finally {
      if (mounted) _setBusy(null);
    }
  }

  void _setBusy(String? busy) {
    setState(() => _busy = busy);
    _busyNote.value = busy;
  }

  @override
  void dispose() {
    _busyNote.dispose();
    super.dispose();
  }

  /// The game's id in the decision log. From the seed, which is saved, so a
  /// continued game keeps its id.
  static String _gameId(int seed) => '$seed';

  /// A game whose decisions and end go to the decision log.
  Future<GameController> _controller(
    List<SeatInfo> seats,
    int seed,
    GameStore store, {
    List<String> replay = const [],
    Map<(int, int), String?> reasons = const {},
  }) async {
    final docs = await widget.device.documents();
    final log = decisionLogFile(docs, gameId: _gameId(seed));
    return GameController(
      seats: seats,
      seed: seed,
      store: store,
      replay: replay,
      reasons: reasons,
      onDecision: log.onDecision,
      onGameEnd: (record) => log.onGameEnd(record, [
        for (final s in seats) s.kind == 'llm' ? 'local_llm' : s.kind,
      ]),
    );
  }

  Future<void> _play(
    List<SeatInfo> seats,
    int seed, {
    List<String> replay = const [],
    Map<(int, int), String?> reasons = const {},
  }) async {
    final controller = await _controller(
      seats,
      seed,
      widget.games,
      replay: replay,
      reasons: reasons,
    );
    final nav = _nav.currentState;
    if (nav == null || !mounted) {
      controller.dispose();
      return;
    }
    unawaited(_device.keepAwake(true));
    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => GameFlow(
          controller: controller,
          screen: TableScreen(
            controller: controller,
            showReasoningLive: _settings.showReasoningLive,
          ),
        ),
      ),
    );
    unawaited(_device.keepAwake(false));
    await _loadSaved();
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
  }

  void _playBot() => _once(() => _play([_humanSeat(), _botSeat()], _newSeed()));

  void _playModel(ModelInfo m) => _once(() async {
    final seed = _newSeed();
    final seat = await _llmSeat(m, seed);
    if (seat != null) await _play([_humanSeat(), seat], seed);
  });

  void _continue() => _once(_continueSaved);

  Future<void> _continueSaved() async {
    final saved = _saved;
    if (saved == null) return;
    final seats = <SeatInfo>[];
    for (final p in saved.players) {
      if (p == 'human') {
        seats.add(_humanSeat());
      } else if (p == 'bot') {
        seats.add(_botSeat());
      } else {
        final m = modelById(p);
        if (m == null || !_downloads.installed.contains(m.id)) {
          _openModels();
          return;
        }
        final seat = await _llmSeat(m, saved.seed);
        if (seat == null) return;
        seats.add(seat);
      }
    }
    await _play(
      seats,
      saved.seed,
      replay: saved.actions,
      reasons: await readReasons(
        await widget.device.documents(),
        gameId: _gameId(saved.seed),
      ),
    );
  }

  void _watch() {
    unawaited(
      _nav.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => ValueListenableBuilder(
            valueListenable: _busyNote,
            builder: (_, busy, _) => MatchSetup(
              downloads: _downloads,
              onStart: _startMatch,
              onModels: _openModels,
              busy: busy,
            ),
          ),
        ),
      ),
    );
  }

  /// Plays [first] against [second] (null is the Bot) on the spectator
  /// screen, in place of the match setup.
  void _startMatch(ModelInfo? first, ModelInfo? second) => _once(() async {
    final seed = _newSeed();
    final opened = <String, LlmClient>{};
    final seats = <SeatInfo>[];
    for (final m in [first, second]) {
      if (m == null) {
        seats.add(_botSeat());
        continue;
      }
      final seat = await _llmSeat(m, seed, opened: opened);
      if (seat == null) return;
      seats.add(seat);
    }
    final controller = await _controller(
      seats,
      seed,
      // A match is kept for Results once finished, but never replaces the
      // game you can continue.
      FinishedOnlyGameStore(widget.games),
    );
    final nav = _nav.currentState;
    if (nav == null || !mounted) {
      controller.dispose();
      return;
    }
    unawaited(_device.keepAwake(true));
    await nav.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => GameFlow(
          controller: controller,
          autoContinue: const Duration(seconds: 3),
          screen: SpectatorScreen(controller: controller),
        ),
      ),
    );
    unawaited(_device.keepAwake(false));
  });

  void _openModels() {
    unawaited(
      _nav.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => ModelsScreen(downloads: _downloads),
        ),
      ),
    );
  }

  void _openResults() {
    unawaited(
      _nav.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => ResultsScreen(games: widget.games, device: _device),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Gin vs LLM',
      navigatorKey: _nav,
      scaffoldMessengerKey: _messenger,
      theme: buildTheme(),
      themeMode: ThemeMode.dark,
      home: HomeScreen(
        downloads: _downloads,
        settings: _settings,
        onPlayBot: _playBot,
        onPlayModel: _playModel,
        onModels: _openModels,
        onResults: _openResults,
        onWatch: _watch,
        continueDetail: _savedDetail,
        onContinue: _continue,
        busy: _busy,
      ),
    );
  }
}
