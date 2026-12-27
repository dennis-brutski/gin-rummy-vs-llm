import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/decision_log_file.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_app/src/results/results_model.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

import 'support/memory_added_models_file.dart';

Future<List<LogRecord>> _records(String jsonl) =>
    parseDecisionLog(Stream.fromIterable(const LineSplitter().convert(jsonl)));

/// Terse wins games 1 and 2 (once from each seat) and loses game 3.
const _threeGames = '''
{"type":"decision","game_id":"1","seat":1,"valid":true,"fallback":false,"latency_ms":{"model":900,"total":1000}}
{"type":"game","game_id":"1","players":["You","terse"],"player_types":["human","local_llm"],"winner":1,"final_scores":[20,220],"hands":5}
{"type":"decision","game_id":"2","seat":0,"valid":false,"fallback":true,"latency_ms":{"model":1900,"total":2000}}
{"type":"game","game_id":"2","players":["terse","You"],"player_types":["local_llm","human"],"winner":0,"final_scores":[210,0],"hands":4}
{"type":"decision","game_id":"3","seat":1,"valid":true,"fallback":false,"latency_ms":{"model":2900,"total":3000}}
{"type":"game","game_id":"3","players":["You","terse"],"player_types":["human","local_llm"],"winner":0,"final_scores":[230,40],"hands":6}
''';

/// Names players as the app does with only the built-in models.
final label = builtInCatalog().label;

void main() {
  test('summarize counts games, wins and rates', () async {
    final r = summarize(await _records(_threeGames)).single;
    expect((r.a.name, r.b.name), ('You', 'terse'));
    expect(r.games, 3);
    expect(r.a.wins, 1);
    expect(r.b.wins, 2);
    expect(r.a.ci, wilson(1, 3));
    expect(r.b.ci, wilson(2, 3));
    expect(r.b.moves.meanSeconds, closeTo(2.0, 1e-9));
    expect(r.b.moves.p95Seconds, closeTo(3.0, 1e-9));
    expect(r.b.moves.illegalRate, closeTo(1 / 3, 1e-9));
    expect(r.b.moves.fallbackRate, closeTo(1 / 3, 1e-9));
    // The human's moves are not logged.
    final human = r.a.moves;
    expect(
      (
        human.meanSeconds,
        human.p95Seconds,
        human.illegalRate,
        human.fallbackRate,
      ),
      (0.0, 0.0, 0.0, 0.0),
    );
  });

  test('p95 is the nearest rank, not the maximum', () {
    final r = summarize([
      for (var i = 1; i <= 20; i++)
        LoggedDecision(
          gameId: '1',
          seat: 0,
          outcome: DecisionOutcome(seconds: i.toDouble()),
        ),
      const LoggedGame(gameId: '1', players: ['a', 'b'], winner: 0),
    ]).single;
    expect(r.a.moves.p95Seconds, 19.0);
  });

  test('pairs are kept apart and an unfinished game counts nowhere', () async {
    final rs = summarize(
      await _records('''
$_threeGames
{"type":"decision","game_id":"4","seat":1,"valid":false,"fallback":true,"latency_ms":{"total":9000}}
{"type":"game","game_id":"5","players":["terse","Level 1 bot"],"player_types":["local_llm","bot"],"winner":1,"final_scores":[0,200],"hands":5}
'''),
    );
    expect(
      [for (final r in rs) (r.a.name, r.b.name, r.games, r.a.wins, r.b.wins)],
      [('You', 'terse', 3, 1, 2), ('Level 1 bot', 'terse', 1, 1, 0)],
    );
    expect(rs.first.b.moves.meanSeconds, closeTo(2.0, 1e-9));
  });

  test('a model against itself keeps its seats apart', () async {
    final r = summarize(
      await _records('''
{"type":"decision","game_id":"1","seat":0,"valid":true,"fallback":false,"latency_ms":{"total":1000}}
{"type":"decision","game_id":"1","seat":1,"valid":true,"fallback":false,"latency_ms":{"total":4000}}
{"type":"game","game_id":"1","players":["terse","terse"],"player_types":["local_llm","local_llm"],"winner":1,"final_scores":[0,200],"hands":5}
'''),
    ).single;
    expect((r.a.wins, r.b.wins), (0, 1));
    expect((r.a.moves.meanSeconds, r.b.moves.meanSeconds), (1.0, 4.0));
  });

  test('a move logged twice counts once', () async {
    // The app was killed between logging the move and saving the game.
    final r = summarize(
      await _records('''
{"type":"decision","game_id":"1","hand_no":1,"turn":1,"seat":1,"valid":false,"fallback":true,"latency_ms":{"total":9000}}
{"type":"decision","game_id":"1","hand_no":1,"turn":1,"seat":1,"valid":true,"fallback":false,"latency_ms":{"total":1000}}
{"type":"decision","game_id":"1","hand_no":1,"turn":3,"seat":1,"valid":false,"fallback":false,"latency_ms":{"total":3000}}
{"type":"game","game_id":"1","players":["You","terse"],"player_types":["human","local_llm"],"winner":1,"final_scores":[0,200],"hands":5}
'''),
    ).single;
    expect((r.b.moves.illegalRate, r.b.moves.fallbackRate), (0.5, 0.0));
    expect((r.b.moves.meanSeconds, r.b.moves.p95Seconds), (2.0, 3.0));
  });

  test('no lines, no pairs', () => expect(summarize(const []), isEmpty));

  group('settings', () {
    /// A decision of [seat] in [game], asked in [mode] with [prompt].
    LoggedDecision move(
      String game,
      int seat,
      String? mode, {
      String? prompt = 'v1',
      double seconds = 1,
    }) => LoggedDecision(
      gameId: game,
      seat: seat,
      mode: mode,
      promptVersion: prompt,
      outcome: DecisionOutcome(seconds: seconds),
    );

    /// You against terse.
    LoggedGame game(String id, {required int winner}) => LoggedGame(
      gameId: id,
      players: const ['You', 'terse'],
      playerTypes: const ['human', 'local_llm'],
      winner: winner,
    );

    /// Settings, games, wins and speed of terse in each pair with you.
    List<(String?, int, int, double)> terse(List<LogRecord> log) => [
      for (final p in summarize(log))
        (p.b.settings, p.games, p.b.wins, p.b.moves.meanSeconds),
    ];

    test('one model in two modes gives two pairs', () {
      final log = [
        move('1', 1, 'json_reason', seconds: 4),
        game('1', winner: 1),
        move('2', 1, 'json_action'),
        game('2', winner: 0),
        move('3', 1, 'json_reason', seconds: 2),
        game('3', winner: 1),
      ];
      expect(terse(log), [
        ('With reason · prompt v1', 2, 2, 3.0),
        ('Action only · prompt v1', 1, 0, 1.0),
      ]);
      final pairs = summarize(log);
      expect(pairs.first.b.ci, wilson(2, 2));
      expect(pairs.last.b.ci, wilson(0, 1));
      // The totals still cover both.
      final tab = resultTabs(log, const []).vsYou;
      expect((tab.pairs.length, tab.games, tab.moves.moves), (2, 3, 3));
    });

    test('two prompt versions give two pairs', () {
      expect(
        terse([
          move('1', 1, 'score'),
          game('1', winner: 1),
          move('2', 1, 'score', prompt: 'v2', seconds: 2),
          game('2', winner: 0),
        ]),
        [('Score · prompt v1', 1, 1, 1.0), ('Score · prompt v2', 1, 0, 2.0)],
      );
    });

    test('a game with different settings counts as mixed', () {
      expect(
        terse([
          move('1', 1, 'json_reason'),
          game('1', winner: 1),
          move('2', 1, 'json_reason'),
          move('2', 1, 'json_action'),
          game('2', winner: 0),
          move('3', 1, 'json_reason'),
          move('3', 1, 'json_reason', prompt: 'v2'),
          game('3', winner: 1),
        ]),
        [('With reason · prompt v1', 1, 1, 1.0), ('Mixed settings', 2, 1, 1.0)],
      );
    });

    test('a side without decisions or mode has none', () {
      final log = [
        game('1', winner: 1),
        move('2', 1, null),
        game('2', winner: 0),
      ];
      expect(terse(log), [(null, 2, 1, 1.0)]);
      expect(summarize(log).single.a.settings, isNull);
    });

    test('a mode without prompt version shows the mode alone', () {
      expect(
        terse([move('1', 1, 'json_action', prompt: null), game('1', winner: 1)]),
        [('Action only', 1, 1, 1.0)],
      );
    });

    test('each seat has its own settings', () {
      final pair = summarize([
        move('1', 0, 'json_reason'),
        move('1', 1, 'json_action'),
        const LoggedGame(gameId: '1', players: ['terse', 'chatty'], winner: 0),
      ]).single;
      expect(
        (pair.a.name, pair.a.settings),
        ('chatty', 'Action only · prompt v1'),
      );
      expect(
        (pair.b.name, pair.b.settings),
        ('terse', 'With reason · prompt v1'),
      );
    });

    test('a model against itself in two modes is one pair from any seat', () {
      const players = ['terse', 'terse'];
      final pair = summarize([
        move('1', 0, 'json_reason'),
        move('1', 1, 'json_action'),
        const LoggedGame(gameId: '1', players: players, winner: 0),
        move('2', 0, 'json_action'),
        move('2', 1, 'json_reason'),
        const LoggedGame(gameId: '2', players: players, winner: 1),
      ]).single;
      expect(pair.games, 2);
      expect((pair.a.settings, pair.a.wins), ('Action only · prompt v1', 0));
      expect((pair.b.settings, pair.b.wins), ('With reason · prompt v1', 2));
    });
  });

  group('resultTabs', () {
    /// [_threeGames], a watched game 4 and an unfinished game 5.
    Future<List<LogRecord>> log() => _records('''
$_threeGames
{"type":"decision","game_id":"4","seat":0,"valid":false,"fallback":false,"latency_ms":{"total":1000}}
{"type":"decision","game_id":"4","seat":1,"valid":true,"fallback":false,"latency_ms":{"total":1000}}
{"type":"game","game_id":"4","players":["terse","chatty"],"player_types":["local_llm","local_llm"],"winner":0,"final_scores":[200,0],"hands":1}
{"type":"decision","game_id":"5","seat":1,"valid":false,"fallback":true,"latency_ms":{"total":9000}}
''');

    test('splits the games you played from those you watched', () async {
      final tabs = resultTabs(await log(), [
        SavedGame(seed: 3, players: ['human', 'terse'], actions: const []),
        SavedGame(seed: 4, players: ['terse', 'chatty'], actions: const []),
        SavedGame(seed: 6, players: ['level1', 'human'], actions: const []),
      ]);
      List<(String, String, int)> pairs(ResultsTab tab) => [
        for (final p in tab.pairs) (p.a.name, p.b.name, p.games),
      ];
      expect(pairs(tabs.vsYou), [('You', 'terse', 3)]);
      expect(pairs(tabs.roundRobin), [('chatty', 'terse', 1)]);
      // The latest first.
      expect([for (final f in tabs.vsYou.finished) f.game.seed], [6, 3]);
      expect([for (final f in tabs.roundRobin.finished) f.game.seed], [4]);
    });

    test('a side knows whether a human or a model played it', () async {
      final tabs = resultTabs(
        await _records('''
$_threeGames
{"type":"game","game_id":"4","players":["terse","Level 1 bot"],"player_types":["local_llm","bot"],"winner":1}
'''),
        const [],
      );
      final you = tabs.vsYou.pairs.single;
      expect((you.a.isHuman, you.a.isModel), (true, false));
      expect((you.b.isHuman, you.b.isModel), (false, true));
      final bot = tabs.roundRobin.pairs.single.a;
      expect(
        (bot.name, bot.isHuman, bot.isModel),
        ('Level 1 bot', false, false),
      );
    });

    test('totals cover the finished games of the tab', () async {
      final tabs = resultTabs(await log(), const []);
      (int, int, int, int) totals(ResultsTab t) =>
          (t.games, t.moves.moves, t.moves.illegal, t.moves.fallbacks);
      expect(totals(tabs.vsYou), (3, 3, 1, 1));
      expect(totals(tabs.roundRobin), (1, 2, 1, 0));
    });

    test('joins a finished game to its log lines', () async {
      final tabs = resultTabs(await log(), [
        SavedGame(seed: 1, players: ['human', 'terse'], actions: const []),
        SavedGame(seed: 4, players: ['terse', 'chatty'], actions: const []),
      ]);
      final played = tabs.vsYou.finished.single;
      expect(played.logged!.gameId, '1');
      expect(played.decisions.single.outcome.seconds, 1.0);
      expect(played.title(label), 'You vs terse');
      expect(played.detail(label), 'terse won 220–20 · 5 hands');
      final watched = tabs.roundRobin.finished.single;
      expect([for (final d in watched.decisions) d.seat], [0, 1]);
      expect(watched.detail(label), 'terse won 200–0 · 1 hand');
    });

    test('a finished game without log lines counts its moves', () async {
      final tab = resultTabs(await log(), [
        SavedGame(
          seed: 9,
          players: ['human', 'level1'],
          actions: ['pass', 'x'],
        ),
      ]).vsYou;
      final f = tab.finished.single;
      expect(f.logged, isNull);
      expect(f.decisions, isEmpty);
      expect(
        (f.title(label), f.detail(label)),
        ('You vs Level 1 bot', '2 moves'),
      );
    });

    test('a tab is empty without pairs and finished games', () {
      final none = resultTabs(const [], const []);
      expect((none.vsYou.isEmpty, none.roundRobin.isEmpty), (true, true));
      final one = resultTabs(const [], [
        SavedGame(seed: 9, players: ['human', 'level1'], actions: const []),
      ]);
      expect((one.vsYou.isEmpty, one.roundRobin.isEmpty), (false, true));
    });
  });

  group('FileDecisionLog.records', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('gin_log_'));
    tearDown(() => dir.deleteSync(recursive: true));
    Future<List<LogRecord>> read() =>
        FileDecisionLog(dir, share: (_) async {}).records();

    test('is empty without a file', () async {
      expect(await read(), isEmpty);
    });

    test('skips a damaged line and keeps the rest', () async {
      File('${dir.path}/decisions.jsonl').writeAsStringSync(
        '{"type":"game","game_id":"1","players":["a","b"]}\n{"type":"deci\n'
        '{"type":"game","game_id":"2","players":["a","b"]}\n',
      );
      final records = await read();
      expect([for (final r in records) r.gameId], ['1', '2']);
    });
  });
}
