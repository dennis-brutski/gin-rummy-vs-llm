import 'dart:math';

import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

import 'support/fake_client.dart';

/// The first decision of [newGame]: the non-dealer takes or passes the upcard.
GameState _start() => newGame(5);

/// Seat 0 passed the upcard, seat 1 passed too: seat 0 draws.
GameState _drawPhase() {
  var s = newGame(5);
  s = apply(s, legalActions(s).whereType<PassUpcard>().single);
  s = apply(s, legalActions(s).whereType<PassUpcard>().single);
  return s;
}

LlmPlayer _player(
  FakeLlmClient client, {
  AnswerMode mode = AnswerMode.jsonAction,
}) => LlmPlayer(client: client, mode: mode, gameSeed: 5);

Future<Decision> _decide(LlmPlayer p, GameState s) =>
    p.decide(viewFor(s, s.turn), legalActions(s));

void main() {
  test('name is the model', () {
    expect(_player(FakeLlmClient([], model: 'qwen')).name, 'qwen');
  });

  test('valid first answer', () async {
    final s = _drawPhase();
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
    final d = await _decide(_player(client), s);

    expect(d.action, legalActions(s).singleWhere((a) => a.id == 'draw stock'));
    expect(d.reason, isNull);
    expect(d.meta['valid'], isTrue);
    expect(d.meta['retry'], isFalse);
    expect(d.meta['fallback'], isFalse);
    expect(d.meta['error'], isNull);
    expect(d.meta['model'], 'm');
    expect(d.meta['provider'], 'p');
    expect(d.meta['mode'], 'json_action');
    expect(d.meta['prompt_version'], promptVersion);
    expect(d.meta['raw_output'], '{"action": "draw stock"}');
    expect(d.meta['tokens'], {'in': 600, 'out': 8});
    final view = viewFor(s, s.turn);
    expect(d.meta['sampling'], {
      'temperature': 0.2,
      'seed': shuffleSeedFor(5, view),
    });
    final latency = d.meta['latency_ms']! as Map<String, Object?>;
    expect(latency['model'], 120);
    expect(latency['total'], isA<int>());
    expect(
      d.meta['legal_order'],
      client.requests.single.prompt.order.map((a) => a.id).toList(),
    );
    expect(
      (d.meta['legal_order']! as List).toSet(),
      legalActions(s).map((a) => a.id).toSet(),
    );
    expect(d.meta.containsKey('probabilities'), isFalse);
    expect(client.requests.single.seed, shuffleSeedFor(5, view));
  });

  test('the short form is sent and logged', () async {
    final client = FakeLlmClient(['nonsense', '{"action": "draw stock"}']);
    final player = LlmPlayer(
      client: client,
      mode: AnswerMode.jsonAction,
      gameSeed: 5,
      withRules: false,
    );
    final d = await _decide(player, _drawPhase());

    expect(player.withRules, isFalse);
    expect(client.requests.map((r) => r.prompt.system), ['', '']);
    expect(d.meta['prompt_version'], 'v2-short');
  });

  test('reason comes from the model in json_reason mode', () async {
    final client = FakeLlmClient([
      '{"reason": "Nothing to gain.", "action": "pass"}',
    ]);
    final d = await _decide(
      _player(client, mode: AnswerMode.jsonReason),
      _start(),
    );
    expect(d.action, const PassUpcard());
    expect(d.reason, 'Nothing to gain.');
    expect(d.meta['mode'], 'json_reason');
  });

  test('score mode records probabilities', () async {
    final client = FakeLlmClient([
      LlmReply(raw: 'B', action: 'pass', probabilities: {'pass': 0.7}),
    ]);
    final d = await _decide(_player(client, mode: AnswerMode.score), _start());
    expect(d.action, const PassUpcard());
    expect(d.meta['probabilities'], {'pass': 0.7});
  });

  test('bad then good', () async {
    final s = _drawPhase();
    final client = FakeLlmClient([
      LlmReply(raw: 'nonsense', tokensIn: 600, tokensOut: 3, modelMs: 100),
      LlmReply(
        raw: '{"action": "draw stock"}',
        tokensIn: 650,
        tokensOut: 8,
        modelMs: 50,
      ),
    ]);
    final d = await _decide(_player(client), s);

    expect(d.action.id, 'draw stock');
    expect(d.meta['valid'], isFalse);
    expect(d.meta['retry'], isTrue);
    expect(d.meta['fallback'], isFalse);
    expect(d.meta['raw_output'], '{"action": "draw stock"}');
    expect(d.meta['tokens'], {'in': 1250, 'out': 11});
    expect((d.meta['latency_ms']! as Map<String, Object?>)['model'], 150);
    expect(client.requests, hasLength(2));
    expect(
      client.requests[0].prompt.user,
      isNot(contains('Your last answer was not accepted')),
    );
    expect(
      client.requests[1].prompt.user,
      contains(
        'Your last answer was not accepted: the reply was not valid JSON.',
      ),
    );
  });

  test('bad twice falls back to greedy', () async {
    final s = _drawPhase();
    final client = FakeLlmClient(['nonsense', '{"action": "draw"}']);
    final d = await _decide(_player(client), s);

    final greedy = await GreedyPlayer().decide(
      viewFor(s, s.turn),
      legalActions(s),
    );
    expect(d.action, greedy.action);
    expect(d.reason, isNull);
    expect(d.meta['valid'], isFalse);
    expect(d.meta['retry'], isTrue);
    expect(d.meta['fallback'], isTrue);
    expect(d.meta['error'], contains('"draw" is not a legal move'));
    expect(d.meta['raw_output'], '{"action": "draw"}');
  });

  test('client exception falls back to greedy', () async {
    final s = _drawPhase();
    final client = FakeLlmClient([Exception('oom'), Exception('oom')]);
    final d = await _decide(_player(client), s);

    final greedy = await GreedyPlayer().decide(
      viewFor(s, s.turn),
      legalActions(s),
    );
    expect(d.action, greedy.action);
    expect(d.meta['fallback'], isTrue);
    expect(d.meta['retry'], isTrue);
    expect(d.meta['valid'], isFalse);
    expect(d.meta['error'], contains('oom'));
    expect(d.meta['raw_output'], isNull);
  });

  test('client error falls back to greedy', () async {
    final s = _drawPhase();
    final client = _ThrowingClient(() => StateError('native crash'));
    final d = await LlmPlayer(
      client: client,
      mode: AnswerMode.jsonAction,
      gameSeed: 5,
    ).decide(viewFor(s, s.turn), legalActions(s));

    final greedy = await GreedyPlayer().decide(
      viewFor(s, s.turn),
      legalActions(s),
    );
    expect(client.calls, 2);
    expect(d.action, greedy.action);
    expect(d.meta['fallback'], isTrue);
    expect(d.meta['retry'], isTrue);
    expect(d.meta['valid'], isFalse);
    expect(d.meta['error'], contains('native crash'));
    expect(d.meta['raw_output'], isNull);
  });

  test('never returns an illegal action', () async {
    final random = Random(42);
    const junk = [
      'nonsense',
      '{"action": "draw stock"}',
      '{"action": "pass"}',
      '{"action": "knock"}',
      '{"action": "discard A♠"}',
      '{"action": "take discard 9♠"}',
      '{}',
      '',
    ];
    var decisions = 0;
    var seed = 0;
    while (decisions < 200) {
      var s = newGame(seed++);
      for (var i = 0; i < 30 && decisions < 200; i++) {
        final legal = legalActions(s);
        if (legal.isEmpty) break;
        final client = FakeLlmClient([
          junk[random.nextInt(junk.length)],
          junk[random.nextInt(junk.length)],
        ]);
        final d = await LlmPlayer(
          client: client,
          mode: AnswerMode.jsonAction,
          gameSeed: seed,
        ).decide(viewFor(s, s.turn), legal);
        decisions++;
        expect(legal, contains(d.action));
        s = apply(s, d.action);
      }
    }
  });
}

/// A client whose every call throws what [_error] makes, such as an [Error].
final class _ThrowingClient implements LlmClient {
  _ThrowingClient(this._error);

  final Object Function() _error;
  var calls = 0;

  @override
  String get model => 'throwing';

  @override
  String get provider => 'fake';

  @override
  Future<LlmReply> complete(LlmRequest request) async {
    calls++;
    throw _error();
  }
}
