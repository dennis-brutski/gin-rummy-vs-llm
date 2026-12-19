import 'dart:convert';

import 'package:gin_llm/gin_llm.dart';
import 'package:llamadart/llamadart.dart';

import 'model_cache.dart';

/// An [LlmClient] that runs a local GGUF model through llamadart, on the CPU
/// unless loaded with `gpu: true`.
///
/// `json_action` and `json_reason` constrain the reply to a JSON object whose
/// `action` is one of [LlmRequest.choices]; `score` reads the next-token
/// probabilities of the answer letters `A…` and picks the most probable.
final class LlamadartClient implements LlmClient {
  LlamadartClient._(this._engine, this.model, this.backend);

  final LlamaEngine _engine;

  /// The llama.cpp backend the model runs on, such as `CPU`, `Vulkan` or
  /// `CUDA`.
  final String backend;

  @override
  final String model;

  @override
  String get provider => 'llama.cpp';

  /// Loads the model at [modelUri] (a path, URL or `hf://owner/repo/file`);
  /// a remote model is downloaded on the first run and cached.
  ///
  /// [gpu] runs it on a GPU backend: CUDA where an NVIDIA driver loads it,
  /// otherwise Vulkan (see `hooks` in pubspec.yaml). GPU arithmetic can
  /// differ slightly from the CPU's, so a rare move may differ from the
  /// phone's: use it for speed, not for exact replays. Without a GPU backend
  /// or device it throws [LlamaUnsupportedException]; it never falls back to
  /// the CPU.
  ///
  /// [cacheDirectory] is for tests; the default is llamadart's own.
  static Future<LlamadartClient> load(
    String modelUri, {
    bool gpu = false,
    String? cacheDirectory,
  }) async {
    final source = ModelSource.parse(modelUri);
    final LlamaEngine engine;
    try {
      engine = await LlamaEngine.load(
        LlamaModel(source),
        store: ModelFileStore(downloadManager: modelManager(cacheDirectory)),
        params: ModelParams(
          contextSize: 4096,
          device: gpu ? ComputeDevice.gpu : ComputeDevice.cpu,
        ),
      );
    } on LlamaUnsupportedException catch (e) {
      if (!gpu) rethrow;
      throw LlamaUnsupportedException(
        '--device gpu: no GPU backend or device could be loaded '
        '(${e.message}); run without it to use the CPU',
      );
    }
    return LlamadartClient._(
      engine,
      _modelName(source.fileName),
      await engine.getBackendName(),
    );
  }

  Future<void> dispose() => _engine.dispose();

  @override
  Future<LlmReply> complete(LlmRequest request) async {
    final watch = Stopwatch()..start();
    final messages = [
      // An empty system message would still add its markers to the prompt.
      if (request.prompt.system.isNotEmpty)
        LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: request.prompt.system,
        ),
      LlamaChatMessage.fromText(
        role: LlamaChatRole.user,
        text: request.prompt.user,
      ),
    ];
    final reply = request.mode == AnswerMode.score
        ? await _score(messages, request.choices)
        : await _json(messages, request);
    watch.stop();
    return LlmReply(
      raw: reply.raw,
      action: reply.action,
      probabilities: reply.probabilities,
      tokensIn: reply.tokensIn,
      tokensOut: reply.tokensOut,
      modelMs: watch.elapsedMilliseconds,
    );
  }

  Future<_Reply> _json(
    List<LlamaChatMessage> messages,
    LlmRequest request,
  ) async {
    final output = LlamaStructuredOutput<Map<String, dynamic>>.jsonSchema(
      schema: _schema(request),
      decoder: (object) => object,
    );
    final object = await _engine.createStructuredJson(
      messages,
      output: output,
      params: GenerationParams(
        maxTokens: request.maxTokens,
        temp: request.temperature,
        seed: request.seed,
      ),
      enableThinking: false,
    );
    final raw = jsonEncode(object);
    final tokensOut = (await _engine.tokenize(raw, addSpecial: false)).length;
    return _Reply(raw: raw, tokensOut: tokensOut);
  }

  Future<_Reply> _score(
    List<LlamaChatMessage> messages,
    List<String> choices,
  ) async {
    final template = await _engine.chatTemplate(
      messages,
      enableThinking: false,
      includeTokenCount: false,
    );
    final letters = [for (var i = 0; i < choices.length; i++) _letter(i)];
    final candidates = <int>[];
    for (final letter in letters) {
      final tokens = await _engine.tokenize(letter, addSpecial: false);
      candidates.add(tokens.first);
    }
    final scores = await _engine.scoreNextToken(
      template.prompt,
      candidates: candidates,
    );
    final weights = [for (final c in scores.candidates) c.probability];
    final total = weights.fold(0.0, (a, b) => a + b);
    final probabilities = <String, double>{};
    var best = 0;
    for (var i = 0; i < choices.length; i++) {
      probabilities[choices[i]] = total > 0
          ? weights[i] / total
          : 1 / choices.length;
      if (weights[i] > weights[best]) best = i;
    }
    return _Reply(
      raw: letters[best],
      action: choices[best],
      probabilities: probabilities,
      tokensIn: scores.promptTokens,
      tokensOut: 1,
    );
  }
}

/// The JSON schema of a reply: `action` is one of the legal ids; in
/// `json_reason` a `reason` comes first, so the model reasons before it picks.
Map<String, dynamic> _schema(LlmRequest request) {
  final action = {'type': 'string', 'enum': request.choices};
  final withReason = request.mode == AnswerMode.jsonReason;
  return {
    'type': 'object',
    'properties': {
      if (withReason) 'reason': {'type': 'string'},
      'action': action,
    },
    'required': [if (withReason) 'reason', 'action'],
    'additionalProperties': false,
  };
}

String _letter(int i) => String.fromCharCode(0x41 + i);

String _modelName(String fileName) => fileName.toLowerCase().endsWith('.gguf')
    ? fileName.substring(0, fileName.length - 5)
    : fileName;

final class _Reply {
  _Reply({
    required this.raw,
    this.action,
    this.probabilities,
    this.tokensIn,
    this.tokensOut,
  });

  final String raw;
  final String? action;
  final Map<String, double>? probabilities;
  final int? tokensIn;
  final int? tokensOut;
}
