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
    this.description = 'Added by you',
    this.sha256,
    this.mode,
    this.withRules = true,
  });

  @override
  final String id;
  @override
  final String label;

  /// Where llamadart fetches it (`hf://owner/repo/file`, or
  /// `hf://owner/repo@commit/file` for a fixed version), or the absolute path
  /// of a file in the local models folder.
  final String uri;

  /// What it is and how it plays; `Added by you` for a model the catalog
  /// does not describe (added and local ones).
  @override
  final String description;

  @override
  Level? get level => null;

  /// Download size, roughly, in megabytes.
  final int approxMb;

  /// The SHA-256 its download must have, in hex; null, as for every added and
  /// local model: the download is not checked.
  final String? sha256;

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

/// The models offered on the Models screen, each pinned to a commit and the
/// SHA-256 of its file, so that a file replaced later is not installed.
const List<ModelInfo> modelCatalog = [
  ModelInfo(
    id: 'gemma-4-e2b',
    label: 'Gemma 4 E2B',
    uri:
        'hf://unsloth/gemma-4-E2B-it-GGUF'
        '@0314792d7f1f7e229411f620751375812bb9faf2'
        '/gemma-4-E2B-it-Q4_K_M.gguf',
    approxMb: 3100,
    description:
        'A general language model from Google. Says why it plays each move; '
        'weaker than the bots.',
    sha256: '740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8',
  ),
  ModelInfo(
    id: 'qwen3.5-0.8b',
    label: 'Qwen3.5 0.8B',
    uri:
        'hf://unsloth/Qwen3.5-0.8B-GGUF'
        '@6ab461498e2023f6e3c1baea90a8f0fe38ab64d0'
        '/Qwen3.5-0.8B-Q4_K_M.gguf',
    approxMb: 530,
    description:
        'A small, fast language model from Alibaba. Picks moves without '
        'giving reasons.',
    sha256: 'bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517',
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

  /// Whether a model has [uri], ignoring case as Hugging Face does, and the
  /// commit in either link.
  bool hasUri(String uri) {
    final plain = _withoutCommit(uri);
    return models.any((m) => _withoutCommit(m.uri) == plain);
  }

  /// `hf://owner/repo@commit/file` as `hf://owner/repo/file`, in lower case;
  /// any other [uri] only in lower case.
  static String _withoutCommit(String uri) => uri
      .toLowerCase()
      .replaceFirstMapped(RegExp('^(hf://[^/]+/[^/@]+)@[^/]+'), (m) => m[1]!);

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
