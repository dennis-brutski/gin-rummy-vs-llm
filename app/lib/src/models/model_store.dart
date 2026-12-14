import 'package:gin_llm/gin_llm.dart';

import 'model_catalog.dart';

/// Where model files live: which are installed, download, delete, load.
abstract interface class ModelStore {
  /// Ids of those of [models] whose download completed.
  Future<Set<String>> installed(Iterable<ModelInfo> models);

  /// Downloads [m]: the fraction done (0–1); an error if it fails. [m] is
  /// installed only once the stream is done without error.
  Stream<double> download(ModelInfo m);

  Future<void> delete(ModelInfo m);

  /// Loads [m] to play. Every other loaded model is disposed first, except
  /// those whose ids are in [alongside].
  Future<LlmClient> open(ModelInfo m, {Set<String> alongside = const {}});
}
