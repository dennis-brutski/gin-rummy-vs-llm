import 'dart:io';

import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';

import '../models/model_catalog.dart';
import '../models/model_store.dart';

/// A loaded model's client, and what unloads it.
typedef LoadedModel = ({LlmClient client, Future<void> Function() dispose});

/// Loads the model at a [ModelInfo.uri].
typedef ModelLoader = Future<LoadedModel> Function(String uri);

Future<LoadedModel> _loadLlamadart(String uri) async {
  final client = await LlamadartClient.load(uri);
  return (client: client, dispose: client.dispose);
}

/// Models in llamadart's `hf://` cache, and files in the local models folder
/// ([ModelInfo.isLocal]); loaded on the CPU.
///
/// Keeps loaded only the model opened last and those it was opened alongside.
class LlamadartModelStore implements ModelStore {
  /// `load` and `cacheDirectory` are for tests, which have no native runtime
  /// and must not touch llamadart's own cache, the default.
  LlamadartModelStore({this._load = _loadLlamadart, this._cacheDirectory});

  final ModelLoader _load;
  final String? _cacheDirectory;

  /// The loaded models by model id.
  final _loaded = <String, LoadedModel>{};

  /// A local model is installed while its file exists.
  @override
  Future<Set<String>> installed(Iterable<ModelInfo> models) async {
    final cached = await cachedModels([
      for (final m in models)
        if (!m.isLocal) m.uri,
    ], cacheDirectory: _cacheDirectory);
    return {
      for (final m in models)
        if (m.isLocal ? File(m.uri).existsSync() : cached.contains(m.uri)) m.id,
    };
  }

  @override
  Stream<double> download(ModelInfo m) =>
      downloadModel(
        m.uri,
        sha256: m.sha256,
        cacheDirectory: _cacheDirectory,
      );

  @override
  Future<void> delete(ModelInfo m) async {
    await _unload(m.id);
    if (!m.isLocal) {
      return deleteModel(m.uri, cacheDirectory: _cacheDirectory);
    }
    final f = File(m.uri);
    if (f.existsSync()) f.deleteSync();
  }

  /// Opens are run one after another, so two calls never load at once and
  /// no loaded model is left without being disposed.
  @override
  Future<LlmClient> open(ModelInfo m, {Set<String> alongside = const {}}) {
    final result = _opening.then((_) => _open(m, alongside));
    _opening = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _opening = Future.value();

  Future<LlmClient> _open(ModelInfo m, Set<String> alongside) async {
    for (final id in [..._loaded.keys]) {
      if (id != m.id && !alongside.contains(id)) await _unload(id);
    }
    final loaded = _loaded[m.id] ??= await _load(m.uri);
    return loaded.client;
  }

  Future<void> _unload(String id) async {
    await _loaded.remove(id)?.dispose();
  }
}
