import 'package:gin_app/src/models/model_catalog.dart';
import 'package:gin_llm/gin_llm.dart' show AnswerMode;

/// An [AddedModelsFile] in memory; [text] is what was saved, null for none.
class MemoryAddedModelsFile implements AddedModelsFile {
  MemoryAddedModelsFile([this.text]);

  String? text;

  @override
  Future<String?> read() async => text;

  @override
  Future<void> write(String json) async => text = json;
}

/// Two made-up built-in models: the first gives reasons, the second plays in
/// score mode.
const testModels = [
  ModelInfo(
    id: 'chatty-2b',
    label: 'Chatty 2B',
    uri:
        'hf://tester/Chatty-2B-GGUF'
        '@0123456789abcdef0123456789abcdef01234567'
        '/Chatty-2B-Q4_K_M.gguf',
    approxMb: 3100,
    description: 'Says why it plays each move.',
    sha256: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
  ),
  ModelInfo(
    id: 'terse-0.8b',
    label: 'Terse 0.8B',
    uri:
        'hf://tester/Terse-0.8B-GGUF'
        '@89abcdef0123456789abcdef0123456789abcdef'
        '/Terse-0.8B-Q4_K_M.gguf',
    approxMb: 530,
    description: 'Picks moves without giving reasons.',
    sha256: '89abcdef0123456789abcdef0123456789abcdef0123456789abcdef01234567',
    mode: AnswerMode.score,
    withRules: false,
  ),
];

/// A catalog of [testModels] only.
ModelCatalog builtInCatalog() =>
    ModelCatalog(file: MemoryAddedModelsFile(), builtIn: testModels);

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
