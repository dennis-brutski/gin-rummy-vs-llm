import 'package:gin_engine/gin_engine.dart';
import 'package:gin_llm/gin_llm.dart';
import 'package:test/test.dart';

import 'support/fake_client.dart';

Prompt _prompt(AnswerMode mode) {
  final s = newGame(5);
  return buildPrompt(
    viewFor(s, s.turn),
    legalActions(s),
    mode: mode,
    shuffleSeed: 7,
  );
}

void main() {
  test('request choices are the ids in prompt order', () {
    final p = _prompt(AnswerMode.jsonAction);
    final r = LlmRequest(prompt: p, mode: AnswerMode.jsonAction, seed: 3);
    expect(r.choices, [for (final a in p.order) a.id]);
    expect(r.temperature, 0.2);
    expect(r.seed, 3);
  });

  test('max tokens per mode', () {
    int maxTokens(AnswerMode m) =>
        LlmRequest(prompt: _prompt(m), mode: m, seed: 1).maxTokens;
    expect(maxTokens(AnswerMode.jsonAction), 40);
    expect(maxTokens(AnswerMode.jsonReason), 120);
    expect(maxTokens(AnswerMode.score), 1);
  });

  test('fake client plays its script in order', () async {
    final reply = LlmReply(raw: 'B', action: 'pass', modelMs: 5);
    final fake = FakeLlmClient(['first', reply, Exception('oom')]);
    final req = LlmRequest(
      prompt: _prompt(AnswerMode.jsonAction),
      mode: AnswerMode.jsonAction,
      seed: 1,
    );
    expect((await fake.complete(req)).raw, 'first');
    expect(await fake.complete(req), same(reply));
    await expectLater(fake.complete(req), throwsA(isA<Exception>()));
    expect(fake.requests, hasLength(3));
  });
}
