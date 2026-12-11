import 'prompt.dart';

/// One request to a model: the prompt plus sampling settings.
final class LlmRequest {
  LlmRequest({
    required this.prompt,
    required this.mode,
    required this.seed,
    this.temperature = 0.2,
    int? maxTokens,
  }) : choices = List.unmodifiable([for (final a in prompt.order) a.id]),
       maxTokens = maxTokens ?? _maxTokensFor(mode);

  final Prompt prompt;
  final AnswerMode mode;

  /// The legal action ids in [Prompt.order]; letter `A` is `choices[0]`.
  final List<String> choices;
  final double temperature;
  final int seed;
  final int maxTokens;

  static int _maxTokensFor(AnswerMode mode) => switch (mode) {
    AnswerMode.jsonAction => 40,
    AnswerMode.jsonReason => 120,
    AnswerMode.score => 1,
  };
}

/// A model's answer to an [LlmRequest].
final class LlmReply {
  LlmReply({
    required this.raw,
    this.action,
    Map<String, double>? probabilities,
    this.tokensIn,
    this.tokensOut,
    this.modelMs = 0,
    this.finishReason,
  }) : probabilities = probabilities == null
           ? null
           : Map.unmodifiable(probabilities);

  /// The model's text as returned.
  final String raw;

  /// The chosen action id, set by `score` clients.
  final String? action;

  /// Action id to probability, `score` mode only.
  final Map<String, double>? probabilities;
  final int? tokensIn;
  final int? tokensOut;
  final int modelMs;
  final String? finishReason;
}

/// The only way `gin_llm` talks to a model.
abstract interface class LlmClient {
  String get model;
  String get provider;
  Future<LlmReply> complete(LlmRequest request);
}
