import 'dart:async';

import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../models/hugging_face.dart';
import '../models/model_catalog.dart';
import 'theme.dart';

/// Asks for a Hugging Face link, shows what it points to and, on Download,
/// adds the model to [catalog]. Returns the added model, or null.
Future<ModelInfo?> showAddModelDialog(
  BuildContext context, {
  required HuggingFace hf,
  required ModelCatalog catalog,
}) => showDialog<ModelInfo>(
  context: context,
  builder: (_) => _AddModelDialog(hf: hf, catalog: catalog),
);

/// The answer choices offered without a `gin-rummy.json`.
const _answers = <(String, AnswerMode?)>[
  ('App setting', null),
  ('Picks a letter', AnswerMode.score),
  ('Writes the move', AnswerMode.jsonAction),
  ('Writes the move and a reason', AnswerMode.jsonReason),
];

class _AddModelDialog extends StatefulWidget {
  const _AddModelDialog({required this.hf, required this.catalog});

  final HuggingFace hf;
  final ModelCatalog catalog;

  @override
  State<_AddModelDialog> createState() => _AddModelDialogState();
}

class _AddModelDialogState extends State<_AddModelDialog> {
  /// Counts lookups; an answer for an older one is dropped.
  int _lookup = 0;

  String _text = '';
  ModelLink? _link;
  bool _loading = false;

  /// Why Hugging Face could not be read.
  String? _error;

  /// The repo's `.gguf` files, once read.
  List<RepoFile>? _files;

  /// A valid `gin-rummy.json` naming a file in the repo.
  GinRummyJson? _json;

  /// The name in [_json], unless the file it names is already added under it.
  String? _name;

  /// Whether the choices are shown: [_json] is missing, or the file it would
  /// add is already in the catalog.
  bool _choosing = false;

  /// Why the repo's `gin-rummy.json` cannot be used.
  String? _jsonError;

  /// The chosen file.
  String? _file;
  AnswerMode? _mode;
  bool _rules = true;
  bool _adding = false;

  Future<void> _onChanged(String text) async {
    final lookup = ++_lookup;
    final link = parseModelLink(text);
    setState(() {
      _text = text.trim();
      _link = link;
      _error = null;
      _files = null;
      _json = null;
      _name = null;
      _choosing = false;
      _jsonError = null;
      _file = link?.file;
      _mode = null;
      _rules = true;
      _loading = link != null && !_known(link.file);
    });
    if (!_loading) return;
    final l = link!;
    final files = widget.hf.ggufFiles(l.owner, l.repo);
    final json = widget.hf.ginRummyJson(l.owner, l.repo);
    try {
      await Future.wait([files, json]);
    } on Object catch (e) {
      if (lookup != _lookup || !mounted) return;
      setState(() => _fail(e));
      return;
    }
    final (f, j) = (await files, await json);
    if (lookup != _lookup || !mounted) return;
    setState(() => _read(f, j));
  }

  /// Takes in what the repo has.
  void _read(List<RepoFile> files, String? jsonText) {
    _loading = false;
    _files = files;
    final names = {for (final f in files) f.path};
    if (jsonText != null) {
      try {
        final json = parseGinRummyJson(jsonText);
        if (names.contains(json.file)) {
          _json = json;
          _name = _known(json.file) ? null : json.name;
          _mode = json.answer;
          _rules = json.rules;
        } else {
          _jsonError = 'gin-rummy.json names ${json.file}, not in this repo';
        }
      } on FormatException catch (e) {
        _jsonError = e.message;
      }
    }
    if (_file == null || !names.contains(_file)) {
      _file = _json?.file ?? (files.length == 1 ? files.single.path : null);
    }
    _choosing = _json == null || _known(_file);
  }

  void _fail(Object error) {
    _loading = false;
    _error = switch (error) {
      HuggingFaceException(:final message) => message,
      TimeoutException() => 'Hugging Face did not answer in time',
      _ => 'Could not read Hugging Face: $error',
    };
  }

  String? _uriOf(String? file) {
    final link = _link;
    if (link == null || file == null) return null;
    return 'hf://${link.owner}/${link.repo}/$file';
  }

  /// Whether [file] in the linked repo is already in the catalog.
  bool _known(String? file) {
    final uri = _uriOf(file);
    return uri != null && widget.catalog.hasUri(uri);
  }

  RepoFile? get _chosen =>
      _files?.where((f) => f.path == _file).firstOrNull;

  /// What [file] is called once added.
  String _labelOf(String file) => _name ?? _withoutGguf(file);

  ModelInfo? get _model {
    final chosen = _chosen;
    if (chosen == null || _known(chosen.path)) return null;
    final uri = _uriOf(chosen.path)!;
    return ModelInfo(
      id: uri,
      label: _labelOf(chosen.path),
      uri: uri,
      approxMb: (chosen.bytes / 1e6).round(),
      mode: _mode,
      withRules: _rules,
    );
  }

  Future<void> _add(ModelInfo m) async {
    setState(() => _adding = true);
    await widget.catalog.add(m);
    if (mounted) Navigator.of(context).pop(m);
  }

  @override
  Widget build(BuildContext context) {
    final model = _model;
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: const Text(
        'Add a model',
        style: TextStyle(fontFamily: 'Space Grotesk', fontSize: 20),
      ),
      content: SizedBox(
        width: 360,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final trust = [
              if (model != null) ...[
                const SizedBox(height: 12),
                _note(
                  'Only add models from publishers you trust. A harmful file '
                  'could misuse this app.',
                ),
              ],
            ];
            // Always in view, unless the keyboard leaves too little room:
            // then it scrolls with the rest.
            final pinned =
                constraints.maxHeight >=
                MediaQuery.textScalerOf(context).scale(240);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          autofocus: true,
                          decoration: const InputDecoration(
                            labelText: 'Link',
                            hintText: 'huggingface.co/owner/repo',
                          ),
                          onChanged: _onChanged,
                        ),
                        const SizedBox(height: 16),
                        ..._body(),
                        if (!pinned) ...trust,
                      ],
                    ),
                  ),
                ),
                if (pinned) ...trust,
              ],
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: model == null || _adding ? null : () => _add(model),
          child: const Text('Download'),
        ),
      ],
    );
  }

  List<Widget> _body() {
    final link = _link;
    if (_text.isEmpty) return const [];
    if (link == null) return [_note('Not a Hugging Face model link')];
    if (_known(link.file)) return [_note('Already in your models')];
    if (_loading) {
      return const [
        Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.amber,
            ),
          ),
        ),
      ];
    }
    if (_error case final error?) return [_note(error)];
    final files = _files;
    if (files == null) return const [];
    final json = _json;
    if (json != null && !_choosing) return _found(json);
    return [
      if (json != null) ...[
        _foundNote(),
        ..._promptWarning(json),
        const SizedBox(height: 12),
      ],
      if (_known(_file)) ...[
        _note('Already in your models'),
        const SizedBox(height: 12),
      ],
      if (_jsonError case final e?) ...[_note(e), const SizedBox(height: 12)],
      _heading('File'),
      _fileChips(files),
      const SizedBox(height: 12),
      _heading('How it answers'),
      _chips([
        for (final (label, mode) in _answers)
          (label, _mode == mode, () => _mode = mode),
      ]),
      const SizedBox(height: 12),
      _heading('Rules in the prompt'),
      _chips([
        ('Yes', _rules, () => _rules = true),
        ('No', !_rules, () => _rules = false),
      ]),
    ];
  }

  /// What the repo's `gin-rummy.json` sets.
  List<Widget> _found(GinRummyJson json) {
    final chosen = _chosen!;
    final answer = _answers.firstWhere((a) => a.$2 == json.answer).$1;
    return [
      _foundNote(),
      const SizedBox(height: 8),
      Row(
        children: [
          Flexible(
            child: Text(
              _labelOf(chosen.path),
              style: const TextStyle(
                fontFamily: 'Space Grotesk',
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '~${(chosen.bytes / 1e6).round()} MB',
            style: const TextStyle(fontSize: 13, color: AppColors.muted),
          ),
        ],
      ),
      const SizedBox(height: 4),
      Text(
        'Answers: ${answer.toLowerCase()} · rules: ${json.rules ? 'yes' : 'no'}',
        style: const TextStyle(fontSize: 13, color: AppColors.muted),
      ),
      ..._promptWarning(json),
    ];
  }

  Widget _foundNote() => const Text(
    '✓ gin-rummy.json found',
    style: TextStyle(fontSize: 14, color: AppColors.teal),
  );

  /// Says when the model was trained on another prompt than the app's.
  List<Widget> _promptWarning(GinRummyJson json) {
    final prompt = json.prompt;
    if (prompt == null || prompt == promptVersion) return const [];
    return [
      const SizedBox(height: 12),
      _note('Trained on prompt $prompt; this app uses $promptVersion'),
    ];
  }

  Widget _note(String text) => Text(
    text,
    style: const TextStyle(fontSize: 14, color: AppColors.amber),
  );

  Widget _heading(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: const TextStyle(fontSize: 13, color: AppColors.muted),
    ),
  );

  /// One chip per file, its name and size wrapped when they need more than
  /// one line.
  Widget _fileChips(List<RepoFile> files) {
    const padding = EdgeInsets.all(8);
    const labelPadding = EdgeInsets.symmetric(horizontal: 8);
    return LayoutBuilder(
      builder: (context, constraints) {
        // A chip measures its label's height before it takes off the padding:
        // without this limit, a wrapped label loses its last line.
        final maxWidth =
            constraints.maxWidth - padding.horizontal - labelPadding.horizontal;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final f in files)
              ChoiceChip(
                padding: padding,
                labelPadding: labelPadding,
                // The chip's own check mark is as wide as the label is high.
                showCheckmark: false,
                label: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: _FileLabel(file: f, selected: _file == f.path),
                ),
                selected: _file == f.path,
                onSelected: (_) => setState(() => _file = f.path),
              ),
          ],
        );
      },
    );
  }

  Widget _chips(List<(String, bool, VoidCallback)> choices) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final (label, selected, choose) in choices)
        ChoiceChip(
          label: Text(label),
          selected: selected,
          onSelected: (_) => setState(choose),
        ),
    ],
  );
}

/// A file's whole name and its size, with a check mark when [selected].
class _FileLabel extends StatelessWidget {
  const _FileLabel({required this.file, required this.selected});

  final RepoFile file;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (selected) ...[
          Icon(Icons.check, size: 18, color: style.color),
          const SizedBox(width: 8),
        ],
        Flexible(
          // Replaces the chip's text defaults, which allow one line only.
          child: DefaultTextStyle(
            style: style,
            child: Text('${file.path} · ~${(file.bytes / 1e6).round()} MB'),
          ),
        ),
      ],
    );
  }
}

String _withoutGguf(String file) => file.toLowerCase().endsWith('.gguf')
    ? file.substring(0, file.length - '.gguf'.length)
    : file;
