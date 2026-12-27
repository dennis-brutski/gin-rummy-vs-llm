import 'dart:convert';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

/// Gives its first choice and a numbered reason; two replies in seven are not
/// legal moves, so some moves are retried and some fall back.
final class _UnsteadyClient implements LlmClient {
  var _calls = 0;

  @override
  String get model => 'unsteady.gguf';

  @override
  String get provider => 'llama.cpp';

  @override
  Future<LlmReply> complete(LlmRequest request) async {
    final n = _calls++;
    // Long enough for a move to be timed above 0 ms.
    if (n < 3) await Future<void>.delayed(const Duration(milliseconds: 5));
    return LlmReply(
      raw: n % 7 < 2
          ? 'no idea'
          : jsonEncode({'reason': 'why $n', 'action': request.choices.first}),
    );
  }
}

Future<List<LogRecord>> _parse(List<Object> lines) => parseDecisionLog(
  Stream.fromIterable([for (final l in lines) l is String ? l : jsonEncode(l)]),
);

Map<String, Object?> _decision({
  String game = 'g',
  int? hand,
  int? turn,
  String? reason,
}) => {
  'type': 'decision',
  'game_id': game,
  'seat': 1,
  'hand_no': ?hand,
  'turn': ?turn,
  'reason': ?reason,
};

Map<String, Object?> _game(String id, {int? winner}) => {
  'type': 'game',
  'game_id': id,
  'players': ['a', 'b'],
  'winner': winner,
};

List<String?> _reasons(List<LogRecord> log) => [
  for (final d in log.whereType<LoggedDecision>()) d.reason,
];

void main() {
  test('a played game reads back as it was logged', () async {
    final lines = <String>[];
    final log = DecisionLog(
      write: lines.add,
      now: () => DateTime.utc(2026),
      gameId: 'g1',
    );
    final played = <(GameState, Decision)>[];
    final r = await playGame(
      [
        GreedyPlayer(),
        LlmPlayer(
          client: _UnsteadyClient(),
          mode: AnswerMode.jsonReason,
          gameSeed: 4,
        ),
      ],
      4,
      onDecision: (before, seat, legal, d) {
        log.onDecision(before, seat, legal, d);
        if (seat == 1) played.add((before, d));
      },
    );
    log.onGameEnd(r, ['bot', 'local_llm']);

    final records = await _parse(lines);
    final decisions = records.whereType<LoggedDecision>().toList();
    expect(decisions, hasLength(played.length));
    for (final (i, (before, d)) in played.indexed) {
      final read = decisions[i];
      expect(read.gameId, 'g1');
      expect((read.handNo, read.turn), (before.handNo, before.history.length));
      expect(read.seat, 1);
      expect(read.model, 'unsteady.gguf');
      expect(read.mode, 'json_reason');
      expect(read.promptVersion, promptVersion);
      expect(read.reason, d.reason);
      expect(read.outcome.illegal, d.meta['valid'] == false);
      expect(read.outcome.fallback, d.meta['fallback']);
      final ms = (d.meta['latency_ms']! as Map)['total'] as int;
      expect(read.outcome.seconds, ms / 1000);
    }
    // The game had every kind of move.
    expect(decisions.map((d) => d.outcome.illegal).toSet(), {true, false});
    expect(decisions.map((d) => d.outcome.fallback).toSet(), {true, false});
    expect(decisions.any((d) => d.outcome.seconds! > 0), isTrue);
    expect(decisions.any((d) => d.reason != null), isTrue);

    final game = records.last as LoggedGame;
    expect(r.winner, isNotNull);
    expect(game.gameId, 'g1');
    expect(game.players, r.players);
    expect(game.playerTypes, ['bot', 'local_llm']);
    expect(game.winner, r.winner);
    expect(game.finalScores, r.finalScores);
    expect(game.hands, r.hands);
  });

  group('parseDecisionLog', () {
    test('gives nothing for an empty log', () async {
      expect(await _parse([]), isEmpty);
    });

    test('keeps the order of the log', () async {
      final log = await _parse([
        _decision(game: '1'),
        _game('1'),
        _decision(game: '2'),
        _game('2'),
      ]);
      expect(
        [
          for (final r in log)
            switch (r) {
              LoggedGame() => 'game ${r.gameId}',
              LoggedDecision() => 'decision ${r.gameId}',
            },
        ],
        ['decision 1', 'game 1', 'decision 2', 'game 2'],
      );
    });

    test('skips lines that are damaged or lack what identifies them', () async {
      final log = await _parse([
        _game('1'),
        '',
        '{"type":"deci',
        '[1, 2]',
        'null',
        {'game_id': 'x', 'seat': 0},
        {'type': 'other', 'game_id': 'x', 'seat': 0},
        {'type': 'decision', 'seat': 0},
        {'type': 'decision', 'game_id': 'x'},
        {
          'type': 'game',
          'players': ['a', 'b'],
        },
        {'type': 'game', 'game_id': 'x'},
        {
          'type': 'game',
          'game_id': 'x',
          'players': ['a'],
        },
        _game('2'),
      ]);
      expect([for (final r in log) r.gameId], ['1', '2']);
    });

    test('any other missing field is null or empty', () async {
      final log = await _parse([
        {'type': 'decision', 'game_id': '1', 'seat': 0},
        {
          'type': 'game',
          'game_id': '1',
          'players': ['a', 'b'],
        },
      ]);
      final d = log.first as LoggedDecision;
      expect((d.handNo, d.turn, d.reason), (null, null, null));
      expect((d.model, d.mode, d.promptVersion), (null, null, null));
      expect((d.outcome.illegal, d.outcome.fallback), (false, false));
      expect(d.outcome.seconds, isNull);
      final g = log.last as LoggedGame;
      expect((g.winner, g.hands), (null, null));
      expect(g.playerTypes, isEmpty);
      expect(g.finalScores, isEmpty);
    });

    test('the networks of a game are read by seat', () async {
      Future<List<String?>> networks(Object? value) async =>
          ((await _parse([
                    {..._game('1'), 'networks': value},
                  ])).single
                  as LoggedGame)
              .networks;
      expect(await networks([null, 'net1024-r4']), [null, 'net1024-r4']);
      expect(await networks(null), isEmpty);
      expect(await networks([null, 7]), isEmpty);
    });

    test('a field of the wrong type counts as missing', () async {
      final log = await _parse([
        {
          ..._decision(),
          'hand_no': 'one',
          'reason': 7,
          'latency_ms': {'total': 'long'},
        },
        {
          ..._game('g'),
          'winner': 'a',
          'final_scores': ['x', 1],
        },
      ]);
      final d = log.first as LoggedDecision;
      expect((d.handNo, d.reason, d.outcome.seconds), (null, null, null));
      final g = log.last as LoggedGame;
      expect(g.winner, isNull);
      expect(g.finalScores, isEmpty);
    });

    test('of a repeated move only the last counts', () async {
      final log = await _parse([
        _decision(hand: 1, turn: 0, reason: 'first'),
        _decision(hand: 1, turn: 2, reason: 'lost'),
        _decision(hand: 1, turn: 2, reason: 'played'),
        _decision(hand: 2, turn: 2, reason: 'other hand'),
        _decision(game: 'h', hand: 1, turn: 2, reason: 'other game'),
      ]);
      expect(_reasons(log), ['first', 'played', 'other hand', 'other game']);
    });

    test('of a repeated game line only the last counts', () async {
      final log = await _parse([
        _game('1', winner: 0),
        _game('1', winner: 1),
        _game('2', winner: 0),
      ]);
      expect(
        [for (final g in log.cast<LoggedGame>()) (g.gameId, g.winner)],
        [('1', 1), ('2', 0)],
      );
    });

    test('without a hand number or turn no move is a repeat', () async {
      final log = await _parse([
        for (final reason in ['a', 'b']) ...[
          _decision(reason: reason),
          _decision(hand: 1, reason: reason),
          _decision(turn: 1, reason: reason),
        ],
      ]);
      expect(_reasons(log), ['a', 'a', 'a', 'b', 'b', 'b']);
    });
  });

  group('DecisionOutcome', () {
    test("a Bot's decision is legal, not a fallback and untimed", () {
      final o = DecisionOutcome.of(Decision(const DrawStock()));
      expect((o.illegal, o.fallback, o.seconds), (false, false, null));
    });

    test("reads a model's decision", () {
      final o = DecisionOutcome.of(
        Decision(
          const DrawStock(),
          meta: const {
            'valid': false,
            'fallback': true,
            'latency_ms': {'model': 900, 'total': 1500},
          },
        ),
      );
      expect((o.illegal, o.fallback, o.seconds), (true, true, 1.5));
    });
  });

  group('MoveStats', () {
    test('is all 0 without moves', () {
      final s = MoveStats(const []);
      expect((s.moves, s.illegal, s.fallbacks), (0, 0, 0));
      expect(s.timed, 0);
      expect((s.illegalRate, s.fallbackRate), (0.0, 0.0));
      expect((s.meanSeconds, s.p95Seconds), (0.0, 0.0));
    });

    test('counts every move, and times the timed ones', () {
      final s = MoveStats(const [
        DecisionOutcome(illegal: true, fallback: true, seconds: 3),
        DecisionOutcome(illegal: true, seconds: 1),
        DecisionOutcome(),
        DecisionOutcome(),
      ]);
      expect((s.moves, s.illegal, s.fallbacks), (4, 2, 1));
      expect(s.timed, 2);
      expect((s.illegalRate, s.fallbackRate), (0.5, 0.25));
      expect((s.meanSeconds, s.p95Seconds), (2.0, 3.0));
    });

    test('p95 is the nearest rank, in any order', () {
      final s = MoveStats([
        for (var i = 20; i >= 1; i--) DecisionOutcome(seconds: i.toDouble()),
      ]);
      expect(s.p95Seconds, 19.0);
    });
  });
}
