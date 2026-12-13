import 'package:gin_engine/gin_engine.dart';

import 'client.dart';
import 'parse.dart';
import 'prompt.dart';

/// A [Player] backed by a language model.
///
/// A reply that is not accepted is retried once with the error stated in the
/// prompt; if the retry fails too, [GreedyPlayer] decides. A client that
/// throws counts as a reply that was not accepted. The model never stalls or
/// breaks a game.
final class LlmPlayer implements Player {
  LlmPlayer({
    required this.client,
    required this.mode,
    required this.gameSeed,
    this.temperature = 0.2,
    this.withRules = true,
  });

  final LlmClient client;
  final AnswerMode mode;
  final int gameSeed;
  final double temperature;

  /// Whether the prompt carries the rules text; false sends the short form.
  final bool withRules;

  static const _attempts = 2;

  @override
  String get name => client.model;

  @override
  Future<Decision> decide(PlayerView view, List<Action> legal) async {
    final total = Stopwatch()..start();
    final seed = shuffleSeedFor(gameSeed, view);
    final legalIds = [for (final a in legal) a.id];

    List<Action> order = const [];
    String? raw;
    String? error;
    int? tokensIn;
    int? tokensOut;
    var modelMs = 0;
    Map<String, double>? probabilities;
    ParsedAction? accepted;
    var attempts = 0;

    while (accepted == null && attempts < _attempts) {
      attempts++;
      final prompt = buildPrompt(
        view,
        legal,
        mode: mode,
        shuffleSeed: seed,
        retryError: error,
        withRules: withRules,
      );
      order = prompt.order;
      final request = LlmRequest(
        prompt: prompt,
        mode: mode,
        seed: seed,
        temperature: temperature,
      );
      final LlmReply reply;
      try {
        reply = await client.complete(request);
      } catch (e) {
        // Any throw, Exception or Error (out of memory, a native adapter's
        // StateError), is a reply that was not accepted.
        error = 'the model failed: $e';
        continue;
      }
      raw = reply.raw;
      tokensIn = _add(tokensIn, reply.tokensIn);
      tokensOut = _add(tokensOut, reply.tokensOut);
      modelMs += reply.modelMs;
      probabilities = reply.probabilities;
      switch (parseReply(reply, mode, legalIds)) {
        case final ParsedAction a:
          accepted = a;
          error = null;
        case ParseError(:final message):
          error = message;
      }
    }

    final Decision chosen;
    if (accepted != null) {
      chosen = Decision(
        legal.firstWhere((a) => a.id == accepted!.id),
        reason: accepted.reason,
      );
    } else {
      final fallback = await GreedyPlayer().decide(view, legal);
      chosen = Decision(fallback.action);
    }
    total.stop();

    return Decision(
      chosen.action,
      reason: chosen.reason,
      meta: {
        'model': client.model,
        'provider': client.provider,
        'mode': mode.wire,
        'prompt_version': promptVersionFor(withRules: withRules),
        'legal_order': [for (final a in order) a.id],
        'raw_output': raw,
        'valid': accepted != null && attempts == 1,
        'retry': attempts > 1,
        'fallback': accepted == null,
        'error': error,
        'tokens': {'in': tokensIn, 'out': tokensOut},
        'latency_ms': {'model': modelMs, 'total': total.elapsedMilliseconds},
        'sampling': {'temperature': temperature, 'seed': seed},
        if (mode == AnswerMode.score) 'probabilities': probabilities,
      },
    );
  }
}

int? _add(int? sum, int? n) => n == null ? sum : (sum ?? 0) + n;
