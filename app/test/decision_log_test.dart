import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gin_app/src/game/decision_log_file.dart';
import 'package:gin_app/src/game/decision_log_store.dart';
import 'package:gin_app/src/game/game_store.dart';
import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';

import 'support/fake_device_services.dart';
import 'support/memory_decision_log.dart';

/// Logs a model's pass on the first move of game [id].
void _logPass(DecisionLogStore log, String id, String reason) {
  final s = newGame(5);
  log
      .ofGame(id)
      .onDecision(
        s,
        s.turn,
        legalActions(s),
        Decision(const PassUpcard(), reason: reason, meta: {'model': 'm'}),
      );
}

void main() {
  late FakeDeviceServices device;
  setUp(() => device = FakeDeviceServices());
  tearDown(() => device.dispose());

  FileDecisionLog file() => FileDecisionLog(device.dir, share: device.share);

  for (final (name, create) in <(String, DecisionLogStore Function())>[
    ('file', file),
    ('memory', MemoryDecisionLog.new),
  ]) {
    group('$name decision log', () {
      test('is empty at first, with nothing to export', () async {
        final log = create();
        expect(await log.records(), isEmpty);
        expect(await log.decisions('5'), isEmpty);
        expect(await log.export(), isFalse);
      });

      test('gives the decisions of one game only', () async {
        final log = create();
        _logPass(log, '5', 'game 5');
        _logPass(log, '15', 'game 15');
        final decisions = await log.decisions('5');
        expect([for (final d in decisions) d.reason], ['game 5']);
        expect(await log.decisions('1'), isEmpty);
      });

      test('gives every game and decision in order', () async {
        final log = create();
        _logPass(log, '5', 'game 5');
        final record = await playGame([GreedyPlayer(), GreedyPlayer()], 2);
        log
            .ofGame('2')
            .onGameEnd(
              record,
              ['human', 'bot'],
              networks: [null, 'net1024-r4'],
            );
        final records = await log.records();
        expect([for (final r in records) r.gameId], ['5', '2']);
        expect(records[0], isA<LoggedDecision>());
        expect((records[1] as LoggedGame).playerTypes, ['human', 'bot']);
        expect((records[1] as LoggedGame).networks, [null, 'net1024-r4']);
      });

      test('exports once something is logged', () async {
        final log = create();
        _logPass(log, '5', 'why');
        expect(await log.export(), isTrue);
      });
    });
  }

  test('the file is decisions.jsonl, one JSON object per line', () async {
    _logPass(file(), '5', 'one');
    _logPass(file(), '6', 'two');
    final f = File('${device.dir.path}/decisions.jsonl');
    final lines = [
      for (final l in f.readAsLinesSync())
        jsonDecode(l) as Map<String, Object?>,
    ];
    expect([for (final l in lines) l['type']], ['decision', 'decision']);
    expect([for (final l in lines) l['game_id']], ['5', '6']);
    expect([for (final l in lines) l['reason']], ['one', 'two']);
  });

  test('exporting shares the file', () async {
    await file().export();
    expect(device.shares, isEmpty);
    _logPass(file(), '5', 'why');
    await file().export();
    expect(
      [for (final f in device.shares.single) f.path],
      ['${device.dir.path}/decisions.jsonl'],
    );
  });

  test('exporting shares the finished games in the same share', () async {
    _logPass(file(), '5', 'why');
    File('${device.dir.path}/finished_games.jsonl').writeAsStringSync('{}\n');
    expect(await file().export(), isTrue);
    expect(
      [for (final f in device.shares.single) f.path],
      [
        '${device.dir.path}/decisions.jsonl',
        '${device.dir.path}/finished_games.jsonl',
      ],
    );
  });

  test('exporting shares the finished games alone without a log', () async {
    File('${device.dir.path}/finished_games.jsonl').writeAsStringSync('{}\n');
    expect(await file().export(), isTrue);
    expect(
      [for (final f in device.shares.single) f.path],
      ['${device.dir.path}/finished_games.jsonl'],
    );
  });

  test('exporting shares the file the game store writes', () async {
    final store = FileGameStore(device.dir);
    await store.addFinished(
      SavedGame(seed: 3, players: ['human', 'level1'], actions: ['pass']),
    );
    expect(await file().export(), isTrue);
    expect(
      [for (final f in device.shares.single) f.path],
      [FileGameStore.finishedFile(device.dir).path],
    );
  });

  test('after a game against a bot, exporting shares both files', () async {
    final record = await playGame([GreedyPlayer(), GreedyPlayer()], 3);
    file().ofGame('3').onGameEnd(record, ['human', 'bot']);
    await FileGameStore(device.dir).addFinished(
      SavedGame(seed: 3, players: ['human', 'level1'], actions: ['pass']),
    );
    expect(await file().export(), isTrue);
    final [decisions, games] = device.shares.single;
    expect(decisions.path, '${device.dir.path}/decisions.jsonl');
    expect(games.path, '${device.dir.path}/finished_games.jsonl');
    final records = await file().records();
    expect((records.single as LoggedGame).gameId, '3');
    expect((await FileGameStore(device.dir).finished()).single.actions, [
      'pass',
    ]);
  });
}
