import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:gin_llm/gin_llm.dart';

import 'bot_catalog.dart';
import 'opponent.dart';

/// A model the app can download and play.
class ModelInfo implements Opponent {
  const ModelInfo({
    required this.id,
    required this.label,
    required this.uri,
    required this.approxMb,
    this.mode,
    this.withRules = true,
  });

  @override
  final String id;
  @override
  final String label;

  /// Where llamadart fetches it (`hf://owner/repo/file`), or the absolute
  /// path of a file in the local models folder.
  final String uri;

  /// Download size, roughly, in megabytes.
  final int approxMb;

  /// The answer mode it always plays in; null: the app's setting decides.
  final AnswerMode? mode;

  /// Whether its prompts carry the rules text.
  final bool withRules;

  @override
  String get detail => '~$approxMb MB';

  /// Whether it answers with a letter only, never a reason, when the app's
  /// answer mode is [appMode]: its effective mode is [AnswerMode.score].
  bool playsWithoutReasons(AnswerMode appMode) =>
      (mode ?? appMode) == AnswerMode.score;

  /// The start of the id of a model in the local models folder.
  static const localPrefix = 'local:';

  /// Whether it is a file in the local models folder, not a download.
  bool get isLocal => id.startsWith(localPrefix);

  Map<String, Object?> toJson() => {
    'id': id,
    'label': label,
    'uri': uri,
    'approxMb': approxMb,
    'mode': mode?.wire,
    'withRules': withRules,
  };

  factory ModelInfo.fromJson(Map<String, Object?> json) {
    final mode = json['mode'] as String?;
    return ModelInfo(
      id: json['id']! as String,
      label: json['label']! as String,
      uri: json['uri']! as String,
      approxMb: (json['approxMb']! as num).toInt(),
      mode: mode == null
          ? null
          : AnswerMode.values.firstWhere((m) => m.wire == mode),
      withRules: json['withRules'] as bool? ?? true,
    );
  }
}

/// [o]'s [Opponent.detail] where an opponent is picked, with `· No reasons`
/// for a model that plays without reasons under the app's [appMode].
String opponentDetail(Opponent o, AnswerMode appMode) =>
    o is ModelInfo && o.playsWithoutReasons(appMode)
    ? '${o.detail} · No reasons'
    : o.detail;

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
  ModelInfo(
    id: 'qwen3.5-0.8b',
    label: 'Qwen3.5 0.8B',
    uri: 'hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_K_M.gguf',
    approxMb: 530,
    // Too slow with the rules text: llama.cpp reads the whole prompt again for
    // every move with this model.
    mode: AnswerMode.score,
    withRules: false,
  ),
];

/// Where the added models are saved, as JSON.
abstract interface class AddedModelsFile {
  /// The saved text, or null if nothing was saved yet.
  Future<String?> read();

  Future<void> write(String json);
}

/// The model files put on the phone by hand, in a folder of their own.
abstract interface class LocalModels {
  /// The models in the folder now.
  Future<List<ModelInfo>> list();
}

/// The models the app knows: the built-in [modelCatalog], then those added
/// by the user, in the order added, then those in the [LocalModels] folder.
/// Every change to the added ones is saved to [AddedModelsFile].
class ModelCatalog extends ChangeNotifier {
  ModelCatalog({required this._file, this._local});

  final AddedModelsFile _file;
  final LocalModels? _local;
  final List<ModelInfo> _added = [];
  List<ModelInfo> _inFolder = const [];

  List<ModelInfo> get models =>
      List.unmodifiable([...modelCatalog, ..._added, ..._inFolder]);

  /// Whether [m] was added by the user, not built in.
  bool isAdded(ModelInfo m) => _added.any((a) => a.id == m.id);

  /// The model with [id], or null.
  ModelInfo? byId(String id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// Whether a model has [uri], ignoring case as Hugging Face does.
  bool hasUri(String uri) {
    final lower = uri.toLowerCase();
    return models.any((m) => m.uri.toLowerCase() == lower);
  }

  /// What screens call a seat or saved player named [name]: the label of
  /// a built-in bot or a model for its id, `You` for `human`, otherwise
  /// [name] itself.
  String label(String name) => switch (name) {
    'human' => 'You',
    _ => botById(name)?.label ?? byId(name)?.label ?? name,
  };

  /// Reads the added models, then the local ones ([loadLocal]); a missing,
  /// empty, broken or unreadable file leaves no added models.
  Future<void> load() async {
    String? text;
    try {
      text = await _file.read();
    } on Object {
      text = null;
    }
    _added
      ..clear()
      ..addAll(_parse(text));
    await loadLocal();
  }

  /// Lists the local models folder again; a folder that cannot be listed
  /// leaves none.
  Future<void> loadLocal() async {
    try {
      _inFolder = await _local?.list() ?? const [];
    } on Object {
      _inFolder = const [];
    }
    notifyListeners();
  }

  /// Adds [m] after the others and saves; a model already known, by id or
  /// by its URI ([hasUri]), is ignored.
  Future<void> add(ModelInfo m) async {
    if (byId(m.id) != null || hasUri(m.uri)) return;
    _added.add(m);
    notifyListeners();
    await _save();
  }

  /// Removes the added model [m] and saves; built-in models stay.
  Future<void> remove(ModelInfo m) async {
    final before = _added.length;
    _added.removeWhere((a) => a.id == m.id);
    if (_added.length == before) return;
    notifyListeners();
    await _save();
  }

  Future<void> _save() =>
      _file.write(jsonEncode([for (final m in _added) m.toJson()]));

  static List<ModelInfo> _parse(String? text) {
    if (text == null || text.trim().isEmpty) return const [];
    try {
      final list = jsonDecode(text) as List<Object?>;
      return [
        for (final e in list) ModelInfo.fromJson(e! as Map<String, Object?>),
      ];
    } on Object {
      return const [];
    }
  }
}
