import 'dart:async';

import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_app/src/models/model_store.dart';
import 'package:gin_llm/gin_llm.dart';

/// A [ModelStore] in memory whose downloads the test drives with [progress],
/// [finish] and [fail].
class FakeModelStore implements ModelStore {
  FakeModelStore({Set<String> installed = const {}})
    : installedIds = {...installed};

  /// Ids of the models that count as installed.
  final Set<String> installedIds;

  /// Ids passed to [download], in order.
  final List<String> downloads = [];

  /// Ids passed to [delete], in order.
  final List<String> deleted = [];

  /// Ids passed to [open], in order.
  final List<String> opened = [];

  final _running = <String, StreamController<double>>{};

  /// The loaded models' clients by model id.
  final _loaded = <String, FakeAppLlmClient>{};

  @override
  Future<Set<String>> installed(Iterable<ModelInfo> models) async => {
    for (final m in models)
      if (installedIds.contains(m.id)) m.id,
  };

  @override
  Stream<double> download(ModelInfo m) {
    downloads.add(m.id);
    final c = StreamController<double>();
    // Stops when cancelled, as the real store's download does.
    c.onCancel = () async {};
    _running[m.id] = c;
    return c.stream;
  }

  /// Reports [fraction] done for the running download of [m].
  void progress(ModelInfo m, double fraction) => _running[m.id]!.add(fraction);

  /// Completes the running download of [m]; [m] is installed.
  Future<void> finish(ModelInfo m) {
    installedIds.add(m.id);
    final c = _running.remove(m.id)!..add(1);
    return c.close();
  }

  /// Fails the running download of [m] with [message].
  Future<void> fail(ModelInfo m, String message) {
    final c = _running.remove(m.id)!..addError(message);
    return c.close();
  }

  @override
  Future<void> delete(ModelInfo m) async {
    deleted.add(m.id);
    installedIds.remove(m.id);
    _unload(m.id);
  }

  void _unload(String id) => _loaded.remove(id)?.unloaded = true;

  @override
  Future<LlmClient> open(
    ModelInfo m, {
    Set<String> alongside = const {},
  }) async {
    opened.add(m.id);
    for (final id in [..._loaded.keys]) {
      if (id != m.id && !alongside.contains(id)) _unload(id);
    }
    return _loaded[m.id] ??= FakeAppLlmClient(m.id);
  }
}

/// Always answers the first legal choice, with a reason; throws once its
/// model is [unloaded].
class FakeAppLlmClient implements LlmClient {
  FakeAppLlmClient(this.model);

  @override
  final String model;

  @override
  String get provider => 'llama.cpp';

  bool unloaded = false;

  @override
  Future<LlmReply> complete(LlmRequest request) async {
    if (unloaded) throw StateError('$model is not loaded');
    return LlmReply(
      raw: '{"reason": "fake reason", "action": "${request.choices.first}"}',
      action: request.mode == AnswerMode.score ? request.choices.first : null,
    );
  }
}

/// A [FakeModelStore] whose [open] returns the client in [clients] for a
/// model id, or a [FakeAppLlmClient] for any other model.
class ScriptedModelStore extends FakeModelStore {
  ScriptedModelStore({super.installed, this.clients = const {}});

  final Map<String, LlmClient> clients;

  @override
  Future<LlmClient> open(
    ModelInfo m, {
    Set<String> alongside = const {},
  }) async {
    final fallback = await super.open(m, alongside: alongside);
    return clients[m.id] ?? fallback;
  }
}

/// Answers each request with `reply(request, n)`, n counting requests from
/// 0; [requests] counts the requests received.
class ScriptedAppLlmClient implements LlmClient {
  ScriptedAppLlmClient(this.model, this.reply);

  @override
  final String model;

  final String Function(LlmRequest request, int n) reply;

  int requests = 0;

  @override
  String get provider => 'llama.cpp';

  @override
  Future<LlmReply> complete(LlmRequest request) async =>
      LlmReply(raw: reply(request, requests++));
}
