import 'bot_catalog.dart';
import 'opponent.dart';

/// A model the app can download and play.
class ModelInfo implements Opponent {
  const ModelInfo({
    required this.id,
    required this.label,
    required this.uri,
    required this.approxMb,
  });

  @override
  final String id;
  @override
  final String label;

  /// Where llamadart fetches it (`hf://owner/repo/file`).
  final String uri;

  /// Download size, roughly, in megabytes.
  final int approxMb;

  @override
  String get detail => '~$approxMb MB';
}

/// The models offered on the Models screen.
const List<ModelInfo> modelCatalog = [
  ModelInfo(
    id: 'qwen3-0.6b',
    label: 'Qwen3 0.6B',
    uri: 'hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf',
    approxMb: 400,
  ),
  ModelInfo(
    id: 'qwen3-1.7b',
    label: 'Qwen3 1.7B',
    uri: 'hf://unsloth/Qwen3-1.7B-GGUF/Qwen3-1.7B-Q4_K_M.gguf',
    approxMb: 1100,
  ),
  ModelInfo(
    id: 'qwen3-4b',
    label: 'Qwen3 4B',
    uri: 'hf://unsloth/Qwen3-4B-GGUF/Qwen3-4B-Q4_K_M.gguf',
    approxMb: 2500,
  ),
  ModelInfo(
    id: 'gemma-4-e2b',
    label: 'Gemma 4 E2B',
    uri: 'hf://unsloth/gemma-4-E2B-it-GGUF/gemma-4-E2B-it-Q4_K_M.gguf',
    approxMb: 3100,
  ),
];

/// The catalog entry with [id], or null.
ModelInfo? modelById(String id) {
  for (final m in modelCatalog) {
    if (m.id == id) return m;
  }
  return null;
}

/// What screens call a seat or saved player named [name]: the label of
/// a built-in bot or catalog model for its id, `You` for `human`, otherwise
/// [name] itself.
String playerLabel(String name) => switch (name) {
  'human' => 'You',
  _ => botById(name)?.label ?? modelById(name)?.label ?? name,
};
