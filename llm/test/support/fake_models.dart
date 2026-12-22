import 'package:gin_llm/commands.dart';
import 'package:gin_llm/gin_llm.dart';

import 'fake_client.dart';

/// Opens fake models by path and notes what was opened and closed.
final class FakeModels {
  /// [_models] by path: a client, or an [Exception] to throw on opening.
  FakeModels(this._models);

  final Map<String, Object> _models;
  final List<({String path, bool gpu})> opened = [];
  final List<String> closed = [];

  Future<LocalModel> open(String path, {required bool gpu}) async {
    final model = _models[path];
    if (model is Exception) throw model;
    opened.add((path: path, gpu: gpu));
    return LocalModel(
      client: model! as LlmClient,
      backend: 'fake-${gpu ? 'gpu' : 'cpu'}',
      close: () async => closed.add(path),
    );
  }
}

/// A model that goes gin or knocks when it can and else plays letter A.
FakeLlmClient knockingClient(String model) => FakeLlmClient.answering((r) {
  final action = r.choices.firstWhere(
    (id) => id.contains('gin') || id.startsWith('knock'),
    orElse: () => r.choices.first,
  );
  return LlmReply(
    raw: 'A',
    action: action,
    probabilities: {for (final id in r.choices) id: id == action ? 0.75 : 0.25},
  );
}, model: model);

/// A model that never answers, so that Greedy plays every move for it.
FakeLlmClient failingClient(String model) =>
    FakeLlmClient.answering((_) => Exception('no answer'), model: model);

/// A sink that throws at the first line starting with [trigger].
final class ThrowingSink implements StringSink {
  ThrowingSink(this.trigger);

  final String trigger;

  @override
  void writeln([Object? object = '']) {
    if ('$object'.startsWith(trigger)) throw StateError('stopped at $trigger');
  }

  @override
  void write(Object? object) {}

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {}

  @override
  void writeCharCode(int charCode) {}
}
