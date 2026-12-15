import 'package:gin_app/src/models/model_catalog.dart';

/// An [AddedModelsFile] in memory; [text] is what was saved, null for none.
class MemoryAddedModelsFile implements AddedModelsFile {
  MemoryAddedModelsFile([this.text]);

  String? text;

  @override
  Future<String?> read() async => text;

  @override
  Future<void> write(String json) async => text = json;
}

/// A catalog of the built-in models only.
ModelCatalog builtInCatalog() => ModelCatalog(file: MemoryAddedModelsFile());

/// An [AddedModelsFile] whose [read] fails, as a file that cannot be read.
class UnreadableAddedModelsFile extends MemoryAddedModelsFile {
  @override
  Future<String?> read() async =>
      throw const FormatException('added_models.json cannot be read');
}

/// [LocalModels] in memory: [models] is what the folder holds now.
class MemoryLocalModels implements LocalModels {
  MemoryLocalModels([List<ModelInfo> models = const []])
    : models = [...models];

  List<ModelInfo> models;

  @override
  Future<List<ModelInfo>> list() async => [...models];
}
