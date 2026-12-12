import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/decision_log_file.dart';
import 'package:gin_app/src/results/results_model.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

Future<List<LogRecord>> _records(String jsonl) =>
    parseDecisionLog(Stream.fromIterable(const LineSplitter().convert(jsonl)));

/// Qwen wins games 1 and 2 (once from each seat) and loses game 3.
const _threeGames = '''
{"type":"decision","game_id":"1","seat":1,"valid":true,"fallback":false,"latency_ms":{"model":900,"total":1000}}
{"type":"game","game_id":"1","players":["You","qwen"],"player_types":["human","local_llm"],"winner":1,"final_scores":[20,220],"hands":5}
{"type":"decision","game_id":"2","seat":0,"valid":false,"fallback":true,"latency_ms":{"model":1900,"total":2000}}
{"type":"game","game_id":"2","players":["qwen","You"],"player_types":["local_llm","human"],"winner":0,"final_scores":[210,0],"hands":4}
{"type":"decision","game_id":"3","seat":1,"valid":true,"fallback":false,"latency_ms":{"model":2900,"total":3000}}
{"type":"game","game_id":"3","players":["You","qwen"],"player_types":["human","local_llm"],"winner":0,"final_scores":[230,40],"hands":6}
''';

void main() {
  test('summarize counts games, wins and rates', () async {
    final r = summarize(await _records(_threeGames)).single;
    expect((r.a, r.b), ('You', 'qwen'));
    expect(r.games, 3);
    expect(r.winsA, 1);
    expect(r.winsB, 2);
    final ci = wilson(1, 3);
    expect(r.ciA, (ci.lo, ci.hi));
    expect(r.meanSecB, closeTo(2.0, 1e-9));
    expect(r.p95SecB, closeTo(3.0, 1e-9));
    expect(r.illegalRateB, closeTo(1 / 3, 1e-9));
    expect(r.fallbackRateB, closeTo(1 / 3, 1e-9));
    // The human's moves are not logged.
    expect(
      (r.meanSecA, r.p95SecA, r.illegalRateA, r.fallbackRateA),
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
    expect(r.p95SecA, 19.0);
  });

  test('pairs are kept apart and an unfinished game counts nowhere', () async {
    final rs = summarize(
      await _records('''
$_threeGames
{"type":"decision","game_id":"4","seat":1,"valid":false,"fallback":true,"latency_ms":{"total":9000}}
{"type":"game","game_id":"5","players":["qwen","Bot"],"player_types":["local_llm","bot"],"winner":1,"final_scores":[0,200],"hands":5}
'''),
    );
    expect(
      [for (final r in rs) (r.a, r.b, r.games, r.winsA, r.winsB)],
      [('You', 'qwen', 3, 1, 2), ('Bot', 'qwen', 1, 1, 0)],
    );
    expect(rs.first.meanSecB, closeTo(2.0, 1e-9));
  });

  test('a model against itself keeps its seats apart', () async {
    final r = summarize(
      await _records('''
{"type":"decision","game_id":"1","seat":0,"valid":true,"fallback":false,"latency_ms":{"total":1000}}
{"type":"decision","game_id":"1","seat":1,"valid":true,"fallback":false,"latency_ms":{"total":4000}}
{"type":"game","game_id":"1","players":["qwen","qwen"],"player_types":["local_llm","local_llm"],"winner":1,"final_scores":[0,200],"hands":5}
'''),
    ).single;
    expect((r.winsA, r.winsB), (0, 1));
    expect((r.meanSecA, r.meanSecB), (1.0, 4.0));
  });

  test('a move logged twice counts once', () async {
    // The app was killed between logging the move and saving the game.
    final r = summarize(
      await _records('''
{"type":"decision","game_id":"1","hand_no":1,"turn":1,"seat":1,"valid":false,"fallback":true,"latency_ms":{"total":9000}}
{"type":"decision","game_id":"1","hand_no":1,"turn":1,"seat":1,"valid":true,"fallback":false,"latency_ms":{"total":1000}}
{"type":"decision","game_id":"1","hand_no":1,"turn":3,"seat":1,"valid":false,"fallback":false,"latency_ms":{"total":3000}}
{"type":"game","game_id":"1","players":["You","qwen"],"player_types":["human","local_llm"],"winner":1,"final_scores":[0,200],"hands":5}
'''),
    ).single;
    expect((r.illegalRateB, r.fallbackRateB), (0.5, 0.0));
    expect((r.meanSecB, r.p95SecB), (2.0, 3.0));
  });

  test('no lines, no pairs', () => expect(summarize(const []), isEmpty));

  group('readDecisionLog', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('gin_log_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('is empty without a file', () async {
      expect(await readDecisionLog(dir), isEmpty);
    });

    test('skips a damaged line and keeps the rest', () async {
      File('${dir.path}/$decisionLogName').writeAsStringSync(
        '{"type":"game","game_id":"1","players":["a","b"]}\n{"type":"deci\n'
        '{"type":"game","game_id":"2","players":["a","b"]}\n',
      );
      final records = await readDecisionLog(dir);
      expect([for (final r in records) r.gameId], ['1', '2']);
    });
  });
}
