import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/game_controller.dart';
import 'package:gin_app/src/game/game_steps.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/models/hugging_face.dart';
import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_downloads.dart';
import 'package:gin_app/src/models/opponent_roster.dart';
import 'package:gin_app/src/settings.dart';
import 'package:gin_app/src/ui/hand_result_screen.dart';
import 'package:gin_app/src/ui/home_screen.dart';
import 'package:gin_app/src/ui/models_screen.dart';
import 'package:gin_app/src/ui/replay_screen.dart';
import 'package:gin_app/src/ui/results_screen.dart';
import 'package:gin_app/src/ui/spectator_screen.dart';
import 'package:gin_app/src/ui/table_screen.dart';
import 'package:gin_app/src/ui/theme.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart' hide Action, Card;

import 'support/fake_device_services.dart';
import 'support/fake_model_store.dart';
import 'support/fake_pacing.dart';
import 'support/memory_added_models_file.dart';
import 'support/memory_decision_log.dart';
import 'support/phone_view.dart';
import 'support/seats.dart';

// Renders every screen at a phone size, in the app's own fonts. Regenerate
// the README's screenshots, from the repo root, with
//
//   SCREENSHOTS=1 bash tool/check.sh test app/test/screenshots_test.dart
//
// Without SCREENSHOTS=1 nothing is written: the test only checks that each
// screen renders and that its text can be read.

const _command =
    'SCREENSHOTS=1 bash tool/check.sh test app/test/screenshots_test.dart';

/// One PNG each, `<name>.png`.
const _names = [
  'home',
  'settings',
  'models',
  'play',
  'play-landscape',
  'hand-result',
  'game-over',
  'spectator',
  'results',
  'replay',
  'replay-hands',
];

final bool _write = Platform.environment['SCREENSHOTS'] == '1';

/// The catalog of an app whose user added [testModels]; none is built in,
/// unless [builtIn] says so.
Future<ModelCatalog> _addedCatalog({List<ModelInfo> builtIn = const []}) async {
  final catalog = ModelCatalog(file: MemoryAddedModelsFile(), builtIn: builtIn);
  for (final m in testModels) {
    await catalog.add(m);
  }
  return catalog;
}

/// Tests run in `app/`.
final _out = Directory('../screenshots');

const _terse = 'terse-0.8b';
const _chatty = 'chatty-2b';

/// The family of the card suits, which the app's own fonts lack.
const _suits = 'Card Suits';

/// The families loaded by [_loadFonts].
final _loaded = <String>{};

/// Loads the app's fonts and icon fonts, and a font for the card suits.
Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final family = entry['family']! as String;
    final loader = FontLoader(family);
    for (final font in entry['fonts']! as List) {
      loader.addFont(rootBundle.load((font as Map)['asset'] as String));
    }
    await loader.load();
    _loaded.add(family);
  }
  final suits = File('test/support/fonts/CardSuits.ttf').readAsBytesSync();
  await (FontLoader(
    _suits,
  )..addFont(Future.value(ByteData.sublistView(suits)))).load();
}

/// The app's theme, with [_suits] for the characters its fonts lack. A phone
/// falls back to a system font there; a test has none.
ThemeData _theme() {
  const fallback = [_suits];
  final theme = buildTheme();
  final button = theme.filledButtonTheme.style!;
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamilyFallback: fallback),
    filledButtonTheme: FilledButtonThemeData(
      style: button.copyWith(
        textStyle: WidgetStatePropertyAll(
          button.textStyle!.resolve({})!.copyWith(fontFamilyFallback: fallback),
        ),
      ),
    ),
  );
}

/// Fails when a text on screen would be drawn as placeholder boxes.
void _expectReadable(WidgetTester tester) {
  final suits = RegExp('[♠♥♦♣]');
  var texts = 0;
  for (final p in tester.allRenderObjects.whereType<RenderParagraph>()) {
    void check(InlineSpan span, TextStyle? inherited) {
      if (span is! TextSpan) return;
      final style = inherited?.merge(span.style) ?? span.style;
      final text = span.text;
      if (text != null && text.isNotEmpty) {
        texts++;
        expect(_loaded, contains(style?.fontFamily), reason: 'font of "$text"');
        if (suits.hasMatch(text)) {
          expect(
            style?.fontFamilyFallback ?? const <String>[],
            contains(_suits),
            reason: 'suit font of "$text"',
          );
        }
      }
      for (final c in span.children ?? const <InlineSpan>[]) {
        check(c, style);
      }
    }

    check(p.text, null);
  }
  expect(texts, greaterThan(0));
}

final _boundary = GlobalKey();

/// Shows [screen] in the app's theme on a phone, 390×844 unless [size] says
/// otherwise.
Future<void> _show(
  WidgetTester tester,
  Widget screen, {
  Size size = const Size(390, 844),
  EdgeInsets insets = EdgeInsets.zero,
}) async {
  setPhoneView(tester, size: size, insets: insets, pixelRatio: 2);
  await tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _theme(),
        home: screen,
      ),
    ),
  );
  await tester.pump();
}

/// Checks the screen now shown and, with SCREENSHOTS=1, writes it to
/// `screenshots/<name>.png`.
Future<void> _shoot(WidgetTester tester, String name) async {
  expect(_names, contains(name));
  expect(tester.takeException(), isNull);
  _expectReadable(tester);
  if (!_write) return;
  // Tests paint shadows as solid blocks unless told otherwise.
  debugDisableShadows = false;
  try {
    for (final o in tester.allRenderObjects) {
      o.markNeedsPaint();
    }
    await tester.pump();
    final boundary =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      _out.createSync(recursive: true);
      File('${_out.path}/$name.png')
          .writeAsBytesSync(png!.buffer.asUint8List(), flush: true);
    });
  } finally {
    debugDisableShadows = true;
  }
}

/// What a model says about [a].
String _reason(Action a) => switch (a) {
  DrawStock() => 'That discard does not fit my hand, so I draw from the stock.',
  TakeDiscard(:final card) ||
  TakeUpcard(:final card) => '$card fits my hand, so I take it.',
  PassUpcard() => 'The upcard does not help me. I pass.',
  Discard(:final card) =>
    '$card is the card I need least, so I let it go and keep my deadwood low.',
  Knock() => 'My deadwood is low enough to knock before they catch up.',
  Gin() || BigGin() => 'Every card is in a meld: gin.',
};

/// The greedy bot, giving reasons and a fixed thinking time as a model does.
class _Model implements Player {
  final _greedy = GreedyPlayer();

  @override
  String get name => 'model';

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final action = (await _greedy.decide(view, legal)).action;
    return Decision(
      action,
      reason: _reason(action),
      meta: const {
        'valid': true,
        'fallback': false,
        'latency_ms': {'model': 2100, 'total': 2100},
      },
    );
  }
}

/// The action ids of a whole game on [seed], greedy on both sides.
Future<List<String>> _ids(int seed) async {
  final ids = <String>[];
  await playGame(
    [GreedyPlayer(), GreedyPlayer()],
    seed,
    onDecision: (_, _, _, d) => ids.add(d.action.id),
  );
  return ids;
}

/// The model's logged decisions of the game [ids] on [seed].
List<LoggedDecision> _decisions(int seed, List<String> ids) => [
  for (final s in replaySteps(seed, ids)!)
    if (s.seat == 1)
      LoggedDecision(
        gameId: '$seed',
        seat: 1,
        handNo: s.before!.handNo,
        turn: s.before!.history.length,
        reason: _reason(s.action!),
        outcome: const DecisionOutcome(seconds: 2.1),
      ),
];

/// How many of [ids] are played before hand [handNo] (null: the last hand).
int _before(int seed, List<String> ids, [int? handNo]) {
  final moves = replaySteps(seed, ids)!.where((s) => s.action != null).toList();
  final hand = handNo ?? moves.last.before!.handNo;
  return moves.where((s) => s.before!.handNo < hand).length;
}

/// Plays from [at] moves into the game [ids] until the hand is over, so the
/// model's reasons are there to show; seat 0 is you.
Future<GameController> _finishHand(int seed, List<String> ids, int at) async {
  final c = GameController(
    seats: [humanSeat(GreedyPlayer()), seatOf(_terse, _Model())],
    seed: seed,
    store: MemoryGameStore(),
    replay: ids.sublist(0, at + 1),
    pacing: const InstantPacing(),
  );
  addTearDown(c.dispose);
  await c.start();
  expect(c.lastHandResult, isNotNull);
  return c;
}

/// A decision log of [games] finished games: [players], who won each, and
/// the model's speed in ms.
List<Map<String, Object?>> _log(
  String id,
  List<String> players,
  List<int> winners, {
  int ms = 0,
  int illegal = 0,
}) => [
  for (final (i, winner) in winners.indexed) ...[
    for (var n = 0; ms > 0 && n < 20; n++)
      {
        'type': 'decision',
        'game_id': '$id-$i',
        'seat': 1,
        'valid': i > 0 || n >= illegal,
        'fallback': false,
        'latency_ms': {'model': ms + 60 * n, 'total': ms + 60 * n},
      },
    {
      'type': 'game',
      'game_id': '$id-$i',
      'players': players,
      'player_types': ['human', ms > 0 ? 'local_llm' : 'bot'],
      'winner': winner,
      'final_scores': winner == 0 ? [221, 64] : [58, 207],
      'hands': 5,
    },
  ],
];

void main() {
  late FakeDeviceServices device;

  setUpAll(_loadFonts);
  setUp(() => device = FakeDeviceServices());
  tearDown(() => device.dispose());

  Future<ModelDownloads> downloads(
    FakeModelStore store, {
    List<ModelInfo> builtIn = const [],
  }) async {
    final d = ModelDownloads(
      store: store,
      catalog: await _addedCatalog(builtIn: builtIn),
      device: device,
    );
    addTearDown(d.dispose);
    await d.refresh();
    return d;
  }

  Future<void> showHome(WidgetTester tester) async {
    await _show(
      tester,
      HomeScreen(
        roster: OpponentRoster(
          downloads: await downloads(
            FakeModelStore(installed: {_chatty, _terse}),
          ),
          catalog: await _addedCatalog(),
          mode: () => AnswerMode.jsonReason,
        ),
        settings: Settings(),
        onPlay: (_) {},
        onModels: () {},
        onResults: () {},
        onWatch: () {},
        continueDetail: 'Hand 3 vs Terse 0.8B · you 42, Terse 0.8B 31',
        onContinue: () {},
      ),
    );
  }

  testWidgets('home', (tester) async {
    await showHome(tester);
    await _shoot(tester, 'home');
  });

  testWidgets('settings', (tester) async {
    await showHome(tester);
    await tester.tap(find.bySemanticsLabel('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Show reasons live'), findsOneWidget);
    await _shoot(tester, 'settings');
  });

  testWidgets('models', (tester) async {
    final store = FakeModelStore(installed: {_terse});
    final d = await downloads(store, builtIn: modelCatalog);
    await _show(
      tester,
      ModelsScreen(downloads: d, catalog: d.catalog, hf: HttpHuggingFace()),
    );
    final chatty = testModels.firstWhere((m) => m.id == _chatty);
    d.download(chatty);
    store.progress(chatty, 0.4);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await _shoot(tester, 'models');
    await store.finish(chatty);
  });

  /// Shows the table a few turns into a hand against a model, a card picked to
  /// discard.
  Future<void> showPlay(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    EdgeInsets insets = EdgeInsets.zero,
  }) async {
    const seed = 2;
    final ids = await _ids(seed);
    final steps = replaySteps(
      seed,
      ids,
    )!.where((s) => s.action != null).toList();
    // A few turns into the second hand, just before the model discards.
    final from = _before(seed, ids, 2) + 6;
    final at = steps.indexWhere(
      (s) => s.seat == 1 && s.action is Discard,
      from,
    );
    final c = GameController(
      seats: [humanSeat(), seatOf(_terse, _Model())],
      seed: seed,
      store: MemoryGameStore(),
      replay: ids.sublist(0, at),
      pacing: const InstantPacing(),
    );
    addTearDown(c.dispose);
    await _show(
      tester,
      TableScreen(controller: c, settings: Settings(showReasoningLive: true)),
      size: size,
      insets: insets,
    );
    await tester.pump(const Duration(seconds: 1));
    // Draw, then pick the card to discard.
    c.act(steps[at + 1].action!);
    await tester.pump(const Duration(seconds: 1));
    final card = (steps[at + 2].action! as Discard).card;
    await tester.tapAt(
      tester.getTopLeft(find.bySemanticsLabel('$card').last) +
          const Offset(4, 40),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Discard $card'), findsOneWidget);
  }

  testWidgets('play', (tester) async {
    await showPlay(tester);
    await _shoot(tester, 'play');
  });

  testWidgets('play in landscape', (tester) async {
    await showPlay(
      tester,
      size: const Size(908, 419),
      insets: const EdgeInsets.only(left: 38, bottom: 20),
    );
    await _shoot(tester, 'play-landscape');
  });

  testWidgets('hand result', (tester) async {
    const seed = 2;
    final ids = await _ids(seed);
    final c = await _finishHand(seed, ids, _before(seed, ids, 2));
    await _show(
      tester,
      HandResultScreen(controller: c, onNext: () {}, onHome: () {}),
    );
    expect(find.text('Next hand'), findsOneWidget);
    await _shoot(tester, 'hand-result');
  });

  testWidgets('game over', (tester) async {
    const seed = 2;
    final ids = await _ids(seed);
    final c = await _finishHand(seed, ids, _before(seed, ids));
    await _show(
      tester,
      HandResultScreen(controller: c, onNext: () {}, onHome: () {}),
    );
    expect(find.textContaining('Game over: '), findsOneWidget);
    await _shoot(tester, 'game-over');
  });

  testWidgets('spectator', (tester) async {
    const seed = 2;
    final ids = await _ids(seed);
    final pacing = SteppedPacing();
    final c = GameController(
      seats: [seatOf(_terse, _Model()), seatOf(_chatty, _Model())],
      seed: seed,
      store: MemoryGameStore(),
      replay: ids.sublist(0, _before(seed, ids, 2) + 1),
      pacing: pacing,
    );
    addTearDown(c.dispose);
    await _show(tester, SpectatorScreen(controller: c));
    for (var i = 0; i < 8; i++) {
      pacing.next();
      await tester.pump();
    }
    expect(c.lastDecision.keys, containsAll([0, 1]));
    expect(c.lastHandResult, isNull);
    await _shoot(tester, 'spectator');
  });

  testWidgets('results', (tester) async {
    const seed = 2;
    final games = MemoryGameStore();
    await games.addFinished(
      SavedGame(
        seed: seed,
        players: ['human', _terse],
        actions: await _ids(seed),
      ),
    );
    final lines = [
      ..._log(
        'a',
        ['You', _chatty],
        [0, 0, 1, 0, 0, 0],
        ms: 900,
        illegal: 4,
      ),
      ..._log('b', ['You', _terse], [0, 1, 0, 1, 0], ms: 2000, illegal: 1),
      ..._log('c', ['You', 'Level 1 bot'], [1, 0, 1, 1]),
    ];
    final log = MemoryDecisionLog()..addAll(lines);
    await _show(
      tester,
      ResultsScreen(games: games, log: log, catalog: await _addedCatalog()),
    );
    // Let the reading of the log finish.
    final loading = find.byType(CircularProgressIndicator);
    for (var i = 0; i < 1000 && loading.evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(loading, findsNothing);
    await _shoot(tester, 'results');
  });

  /// Shows the replay of a game against a model.
  Future<List<ReplayStep>> showReplay(WidgetTester tester) async {
    const seed = 2;
    final ids = await _ids(seed);
    await _show(
      tester,
      ReplayScreen(
        game: SavedGame(seed: seed, players: ['human', _terse], actions: ids),
        decisions: _decisions(seed, ids),
        catalog: await _addedCatalog(),
      ),
    );
    return replaySteps(seed, ids)!;
  }

  testWidgets('replay', (tester) async {
    final steps = await showReplay(tester);
    final at = steps.indexWhere((s) => s.seat == 1 && s.action is DrawStock, 8);
    for (var i = 0; i < at; i++) {
      await tester.tap(find.bySemanticsLabel('Step forward'));
      await tester.pump();
    }
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('New'), findsOneWidget);
    await _shoot(tester, 'replay');
  });

  testWidgets('replay, the list of hands', (tester) async {
    await showReplay(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.bySemanticsLabel('End of hand'));
      await tester.pump();
    }
    await tester.tap(find.textContaining('Hand 2 of '));
    await tester.pumpAndSettle();
    expect(find.text('Choose a hand'), findsOneWidget);
    await _shoot(tester, 'replay-hands');
  });

  test('the README shows every screenshot and how to regenerate them', () {
    final readme = File('../README.md');
    expect(readme.existsSync(), isTrue, reason: 'no README.md');
    final text = readme.readAsStringSync();
    for (final name in _names) {
      expect(text, contains('screenshots/$name.png'));
      expect(File('${_out.path}/$name.png').existsSync(), isTrue, reason: name);
    }
    expect(text, contains(_command));
  });

  test('the README opens with the neural networks and names no model', () {
    final text = File('../README.md').readAsStringSync()
        .replaceAll(RegExp(r'\s+'), ' ');
    expect(
      text,
      startsWith(
        '# Gin Rummy vs Local AI A gin rummy game for Android, built with '
        'Flutter, where your opponent is a neural network running on the '
        'phone itself.',
      ),
    );
    expect(text, isNot(matches(RegExp('gemma|qwen', caseSensitive: false))));
  });
}
