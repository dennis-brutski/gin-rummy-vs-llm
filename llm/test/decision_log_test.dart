import 'dart:convert';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

import 'support/fake_client.dart';

const _specKeys = {
  'ts', 'game_id', 'hand_no', 'turn', 'phase', 'seat', 'player_type', //
  'model', 'provider', 'prompt_version', 'reasoning', 'sampling', 'view',
  'legal', 'raw_output', 'reason', 'action', 'valid', 'retry', 'fallback',
  'error', 'tokens', 'latency_ms', 'cost_usd', 'seed', 'mode', 'legal_order',
  'position', 'type',
};

/// Always answers the first lettered move, for whole games.
final class _FirstChoiceClient implements LlmClient {
  _FirstChoiceClient(this.model);

  @override
  final String model;

  @override
  String get provider => 'fake';

  @override
  Future<LlmReply> complete(LlmRequest request) async =>
      LlmReply(raw: jsonEncode({'action': request.choices.first}));
}

final _clock = DateTime.utc(2026, 12, 11, 9, 30, 15);

({List<String> lines, DecisionLog log}) _log({DateTime Function()? now}) {
  final lines = <String>[];
  final log = DecisionLog(
    write: lines.add,
    now: now ?? () => _clock,
    gameId: 'g1',
  );
  return (lines: lines, log: log);
}

List<Map<String, Object?>> _decoded(List<String> lines) => [
  for (final l in lines) jsonDecode(l) as Map<String, Object?>,
];

/// Seat 0 passed the upcard, seat 1 passed too: seat 0 draws.
GameState _drawPhase() {
  var s = newGame(5);
  s = apply(s, legalActions(s).whereType<PassUpcard>().single);
  s = apply(s, legalActions(s).whereType<PassUpcard>().single);
  return s;
}

Future<Map<String, Object?>> _oneLine(
  GameState s, {
  DateTime Function()? now,
}) async {
  final client = FakeLlmClient(
    [
      LlmReply(
        raw: '{"action": "draw stock"}',
        tokensIn: 600,
        tokensOut: 8,
        modelMs: 120,
      ),
    ],
    model: 'm',
    provider: 'p',
  );
  final player = LlmPlayer(
    client: client,
    mode: AnswerMode.jsonAction,
    gameSeed: 5,
  );
  final legal = legalActions(s);
  final d = await player.decide(viewFor(s, s.turn), legal);
  final out = _log(now: now);
  out.log.onDecision(s, s.turn, legal, d);
  expect(out.lines, hasLength(1));
  return _decoded(out.lines).single;
}

void main() {
  _roundTripTests();

  test("decision line has the spec's fields", () async {
    final s = _drawPhase();
    final line = await _oneLine(s);

    expect(line.keys.toSet(), _specKeys);
    expect(line['type'], 'decision');
    expect(line['game_id'], 'g1');
    expect(line['hand_no'], 1);
    expect(line['turn'], s.history.length);
    expect(line['phase'], 'draw');
    expect(line['seat'], 0);
    expect(line['player_type'], 'p');
    expect(line['model'], 'm');
    expect(line['provider'], 'p');
    expect(line['prompt_version'], promptVersion);
    expect(line['mode'], 'json_action');
    expect(line['reasoning'], isFalse);
    expect(line['legal'], [for (final a in legalActions(s)) a.id]);
    expect(
      (line['legal_order'] as List).toSet(),
      (line['legal'] as List).toSet(),
    );
    expect(line['raw_output'], '{"action": "draw stock"}');
    expect(line['reason'], isNull);
    expect(line['action'], 'draw stock');
    expect(line['valid'], isTrue);
    expect(line['retry'], isFalse);
    expect(line['fallback'], isFalse);
    expect(line['error'], isNull);
    expect(line['tokens'], {'in': 600, 'out': 8});
    expect((line['latency_ms'] as Map)['model'], 120);
    expect(line['cost_usd'], isNull);
    expect(line['seed'], 5);
    expect((line['sampling'] as Map)['temperature'], 0.2);

    final position = line['position'] as Map<String, Object?>;
    expect(position['hands'], [
      for (final h in s.hands) [for (final c in h) c.toString()],
    ]);
    expect(position['stock'], [for (final c in s.stock) c.toString()]);
    expect(position['discard_pile'], [
      for (final c in s.discardPile) c.toString(),
    ]);

    final view = line['view'] as Map<String, Object?>;
    final opponent = s.hands[1].map((c) => c.toString()).toSet();
    expect(view['hand'], [for (final c in s.hands[0]) c.toString()]);
    final viewText = jsonEncode(view);
    for (final c in opponent) {
      expect(viewText.contains(c), isFalse, reason: '$c is the opponent\'s');
    }
    expect(view['stock_count'], s.stock.length);
  });

  test('json_reason decisions log reasoning true', () async {
    final s = _drawPhase();
    final client = FakeLlmClient([
      '{"reason": "keep it simple", "action": "draw stock"}',
    ]);
    final d = await LlmPlayer(
      client: client,
      mode: AnswerMode.jsonReason,
      gameSeed: 5,
    ).decide(viewFor(s, s.turn), legalActions(s));
    final out = _log();
    out.log.onDecision(s, s.turn, legalActions(s), d);
    final line = _decoded(out.lines).single;
    expect(line['reasoning'], isTrue);
    expect(line['reason'], 'keep it simple');
  });

  test('llama.cpp decisions are local_llm', () async {
    final s = _drawPhase();
    final client = FakeLlmClient([
      '{"action": "draw stock"}',
    ], provider: 'llama.cpp');
    final d = await LlmPlayer(
      client: client,
      mode: AnswerMode.jsonAction,
      gameSeed: 5,
    ).decide(viewFor(s, s.turn), legalActions(s));
    final out = _log();
    out.log.onDecision(s, s.turn, legalActions(s), d);
    final line = _decoded(out.lines).single;
    expect(line['player_type'], 'local_llm');
    expect(line['provider'], 'llama.cpp');
  });

  test('bots are not logged', () async {
    final out = _log();
    final r = await playGame(
      [GreedyPlayer(), GreedyPlayer()],
      3,
      onDecision: out.log.onDecision,
    );
    out.log.onGameEnd(r, ['bot', 'bot']);

    final lines = _decoded(out.lines);
    expect(lines, hasLength(1));
    expect(lines.single, {
      'type': 'game',
      'game_id': 'g1',
      'seed': 3,
      'players': r.players,
      'player_types': ['bot', 'bot'],
      'winner': r.winner,
      'final_scores': r.finalScores,
      'hands': r.hands,
      'hand_winners': [for (final h in r.handResults) h.winner],
    });
  });

  test('the game line has the networks by seat when they are given', () async {
    final out = _log();
    final r = await playGame([GreedyPlayer(), GreedyPlayer()], 3);
    out.log.onGameEnd(r, ['human', 'bot'], networks: [null, 'net1024-r4']);
    expect(_decoded(out.lines).single['networks'], [null, 'net1024-r4']);
  });

  test('the game line lists the winner of every hand, null if drawn', () {
    HandResult knock(int winner) => HandResult(
      kind: EndKind.knock,
      winner: winner,
      points: 10,
      undercut: false,
      knocker: winner,
      knockerMelds: null,
      defenderMelds: null,
      laidOff: const [],
    );
    final out = _log();
    out.log.onGameEnd(
      GameRecord(
        seed: 4,
        players: ['m', 'careful'],
        winner: 1,
        finalScores: [10, 120],
        hands: 3,
        handResults: [knock(1), HandResult.drawn, knock(0)],
      ),
      ['local_llm', 'bot'],
    );
    expect(_decoded(out.lines).single['hand_winners'], [1, null, 0]);
  });

  test('two llm seats log separately', () async {
    final out = _log();
    LlmPlayer llm(String model) => LlmPlayer(
      client: _FirstChoiceClient(model),
      mode: AnswerMode.jsonAction,
      gameSeed: 9,
    );
    final r = await playGame(
      [llm('m0'), llm('m1')],
      9,
      maxHands: 2,
      onDecision: out.log.onDecision,
    );
    out.log.onGameEnd(r, ['fake', 'fake']);

    final lines = _decoded(out.lines);
    final decisions = lines.where((l) => l['type'] == 'decision').toList();
    expect(decisions, isNotEmpty);
    for (final seat in [0, 1]) {
      expect(decisions.where((l) => l['seat'] == seat), isNotEmpty);
    }
    for (final l in decisions) {
      expect(l['model'], 'm${l['seat']}');
    }
    final game = lines.last;
    expect(game['type'], 'game');
    expect(game['players'], ['m0', 'm1']);
    expect(lines.where((l) => l['type'] == 'game'), hasLength(1));
  });

  test('ts comes from the injected clock', () async {
    final line = await _oneLine(_drawPhase(), now: () => _clock);
    expect(line['ts'], '2026-12-11T09:30:15.000Z');
  });

  test('a device given to the log is on every line', () async {
    final lines = <String>[];
    final log = DecisionLog(
      write: lines.add,
      now: () => _clock,
      gameId: 'g1',
      device: 'gpu',
    );
    final r = await playGame(
      [
        LlmPlayer(
          client: _FirstChoiceClient('m0'),
          mode: AnswerMode.jsonAction,
          gameSeed: 9,
        ),
        GreedyPlayer(),
      ],
      9,
      maxHands: 1,
      onDecision: log.onDecision,
    );
    log.onGameEnd(r, ['local_llm', 'bot']);

    final decoded = _decoded(lines);
    expect(decoded.where((l) => l['type'] == 'decision'), isNotEmpty);
    expect(decoded.last['type'], 'game');
    for (final l in decoded) {
      expect(l['device'], 'gpu');
    }
  });
}

String _viewText(PlayerView v) => jsonEncode([
  v.seat,
  [for (final c in v.hand) '$c'],
  [for (final c in v.discardPile) '$c'],
  v.stockCount,
  [for (final m in v.history) '${m.seat} ${m.action.id}'],
  v.scores,
  v.phase.name,
  v.handNo,
  v.takenThisTurn?.toString(),
]);

void _roundTripTests() {
  test('the position logs hands_won', () async {
    final s = _drawPhase();
    final line = await _oneLine(s);
    final position = line['position'] as Map<String, Object?>;
    expect(position['hands_won'], s.handsWon);
  });

  test('a logged decision gives back its position line and view', () async {
    final states = <GameState>[];
    final out = _log();
    await playGame(
      [GreedyPlayer(), CarefulPlayer()],
      4,
      onDecision: (before, seat, legal, d) {
        states.add(before);
        out.log.onDecision(
          before,
          seat,
          legal,
          Decision(d.action, meta: const {'model': 'bot'}),
        );
      },
    );
    final records = _decoded(out.lines);
    expect(records, hasLength(states.length));
    expect(states.any((s) => s.takenThisTurn != null), isTrue);
    expect(
      states.any(
        (s) =>
            s.handNo > 1 &&
            s.scores.any((n) => n > 0) &&
            s.handsWon.any((n) => n > 0),
      ),
      isTrue,
    );
    for (var i = 0; i < states.length; i++) {
      final s = states[i];
      final legal = legalActions(s);
      final (rebuilt, rebuiltLegal) = positionOfDecision(records[i]);
      final line = positionJson(rebuilt, rebuiltLegal);
      expect(line, positionJson(s, legal));
      final back = readPositionLine(line, path: 'log', number: i + 1).state;
      expect(
        _viewText(viewFor(back, back.turn)),
        _viewText(viewFor(s, s.turn)),
      );
    }
  });
}
