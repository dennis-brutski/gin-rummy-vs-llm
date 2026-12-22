import 'package:gin_llm/gin_llm.dart';

/// A scripted [LlmClient]: returns the script's items in order.
///
/// A `String` item becomes `LlmReply(raw: item)`, an [LlmReply] is returned
/// as is, an [Exception] is thrown.
final class FakeLlmClient implements LlmClient {
  FakeLlmClient(
    List<Object> script, {
    this.model = 'fake',
    this.provider = 'fake',
  }) : _script = List.of(script);

  /// Answers every request with the item [answer] gives, for whole games.
  FakeLlmClient.answering(
    Object Function(LlmRequest request) answer, {
    this.model = 'fake',
    this.provider = 'fake',
  }) : _script = const [],
       _answer = answer;

  Object Function(LlmRequest request)? _answer;
  final List<Object> _script;
  var _next = 0;

  /// Every request received, in order.
  final List<LlmRequest> requests = [];

  @override
  final String model;

  @override
  final String provider;

  @override
  Future<LlmReply> complete(LlmRequest request) async {
    requests.add(request);
    if (_answer case final answer?) {
      return switch (answer(request)) {
        final LlmReply reply => reply,
        final Exception e => throw e,
        final item => throw ArgumentError('FakeLlmClient: bad answer $item'),
      };
    }
    if (_next >= _script.length) {
      throw StateError('FakeLlmClient: script exhausted after $_next replies');
    }
    final item = _script[_next++];
    return switch (item) {
      final String raw => LlmReply(raw: raw),
      final LlmReply reply => reply,
      final Exception e => throw e,
      _ => throw ArgumentError('FakeLlmClient: bad script item $item'),
    };
  }
}
