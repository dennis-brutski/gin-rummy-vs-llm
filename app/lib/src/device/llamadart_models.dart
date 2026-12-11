import 'package:gin_llm/gin_llm.dart';
import 'package:gin_llm_llamadart/gin_llm_llamadart.dart';

import '../models/model_catalog.dart';
import '../models/model_store.dart';

/// Models in llamadart's `hf://` cache; loaded on the CPU.
///
/// Keeps one model loaded at a time: opening another disposes the last.
class LlamadartModelStore implements ModelStore {
  LlamadartClient? _loaded;
  String? _loadedId;

  @override
  Future<Set<String>> installed() async {
    final cached = await cachedModels([for (final m in modelCatalog) m.uri]);
    return {
      for (final m in modelCatalog)
        if (cached.contains(m.uri)) m.id,
    };
  }

  @override
  Stream<double> download(ModelInfo m) => downloadModel(m.uri);

  @override
  Future<void> delete(ModelInfo m) async {
    if (_loadedId == m.id) await _unload();
    await deleteModel(m.uri);
  }

  /// Opens are run one after another, so two calls never load at once and
  /// no loaded model is left without being disposed.
  @override
  Future<LlmClient> open(ModelInfo m) {
    final result = _opening.then((_) => _open(m));
    _opening = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _opening = Future.value();

  Future<LlmClient> _open(ModelInfo m) async {
    final loaded = _loaded;
    if (loaded != null && _loadedId == m.id) return loaded;
    await _unload();
    final client = await LlamadartClient.load(m.uri);
    _loaded = client;
    _loadedId = m.id;
    return client;
  }

  Future<void> _unload() async {
    final loaded = _loaded;
    _loaded = null;
    _loadedId = null;
    await loaded?.dispose();
  }
}
