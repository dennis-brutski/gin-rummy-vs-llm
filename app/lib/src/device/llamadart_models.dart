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

/// Models in llamadart's `hf://` cache; loaded on the CPU.
///
/// Keeps loaded only the model opened last and those it was opened alongside.
class LlamadartModelStore implements ModelStore {
  /// `load` is for tests, which have no native runtime.
  LlamadartModelStore({this._load = _loadLlamadart});

  final ModelLoader _load;

  /// The loaded models by model id.
  final _loaded = <String, LoadedModel>{};

  @override
  Future<Set<String>> installed(Iterable<ModelInfo> models) async {
    final cached = await cachedModels([for (final m in models) m.uri]);
    return {
      for (final m in models)
        if (cached.contains(m.uri)) m.id,
    };
  }

  @override
  Stream<double> download(ModelInfo m) => downloadModel(m.uri);

  @override
  Future<void> delete(ModelInfo m) async {
    await _unload(m.id);
    await deleteModel(m.uri);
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
