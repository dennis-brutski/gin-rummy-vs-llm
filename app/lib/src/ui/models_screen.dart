import 'package:material_ui/material_ui.dart';

import '../models/hugging_face.dart';
import '../models/model_catalog.dart';
import '../models/model_downloads.dart';
import 'add_model_dialog.dart';
import 'theme.dart';

/// One row per catalog model: size, state, and Download / Retry / Delete.
/// The built-in models come first, under a warning that they play badly;
/// the added and local-folder ones follow under their own heading. Below
/// them, adding a model from a Hugging Face link. Pulling down lists the
/// local models folder again.
class ModelsScreen extends StatelessWidget {
  const ModelsScreen({
    super.key,
    required this.downloads,
    required this.catalog,
    required this.hf,
  });

  final ModelDownloads downloads;

  /// The models listed.
  final ModelCatalog catalog;

  /// Where added models are looked up.
  final HuggingFace hf;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.ground,
        title: const Text(
          'Models',
          style: TextStyle(
            fontFamily: 'Space Grotesk',
            fontSize: 22,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([downloads, catalog]),
          builder: (context, _) {
            final builtIn = [
              for (final m in catalog.models)
                if (!_isYours(m)) m,
            ];
            final yours = [
              for (final m in catalog.models)
                if (_isYours(m)) m,
            ];
            return RefreshIndicator(
              onRefresh: downloads.refresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Models run on this phone, on the CPU. Download one to '
                      'play against it.',
                      style: TextStyle(fontSize: 14, color: AppColors.muted),
                    ),
                    const SizedBox(height: 16),
                    const _UntrainedWarning(),
                    const SizedBox(height: 12),
                    for (final m in builtIn) ...[
                      _row(context, m),
                      const SizedBox(height: 12),
                    ],
                    if (yours.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text(
                        'Your models',
                        style: TextStyle(
                          fontFamily: 'Space Grotesk',
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final m in yours) ...[
                        _row(context, m),
                        const SizedBox(height: 12),
                      ],
                    ],
                    const SizedBox(height: 4),
                    OutlinedButton(
                      onPressed: () => _add(context),
                      child: const Text('+ Add from Hugging Face'),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Added by the user or in the local folder, not built in: not covered by
  /// the warning.
  bool _isYours(ModelInfo m) => catalog.isAdded(m) || m.isLocal;

  Widget _row(BuildContext context, ModelInfo m) => _ModelRow(
    model: m,
    state: downloads.stateOf(m),
    added: _isYours(m),
    onDownload: () => downloads.download(m),
    onDelete: () => _confirmDelete(context, m),
  );

  Future<void> _add(BuildContext context) async {
    final m = await showAddModelDialog(context, hf: hf, catalog: catalog);
    if (m != null) downloads.download(m);
  }

  Future<void> _confirmDelete(BuildContext context, ModelInfo m) async {
    final added = catalog.isAdded(m);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          'Delete ${m.label}?',
          style: const TextStyle(fontFamily: 'Space Grotesk', fontSize: 20),
        ),
        content: Text(
          m.isLocal
              ? 'The ~${m.approxMb} MB file is removed from this phone.'
              : added
              ? 'The ~${m.approxMb} MB file is removed from this phone, and '
                    'the model from your list.'
              : 'The ~${m.approxMb} MB file is removed from this phone. You '
                    'can download it again later.',
          style: const TextStyle(color: AppColors.muted),
        ),
        actions: [
          Semantics(
            label: 'Cancel',
            button: true,
            excludeSemantics: true,
            child: TextButton(
              onPressed: () => Navigator.of(dialog).pop(false),
              child: const Text('Cancel'),
            ),
          ),
          Semantics(
            label: 'Confirm delete',
            button: true,
            excludeSemantics: true,
            child: FilledButton(
              onPressed: () => Navigator.of(dialog).pop(true),
              child: const Text('Delete'),
            ),
          ),
        ],
      ),
    );
    if (ok == true) await downloads.delete(m);
  }
}

/// Above the built-in models only, which are not trained for gin; the added
/// and local ones, listed apart, may be.
class _UntrainedWarning extends StatelessWidget {
  const _UntrainedWarning();

  @override
  Widget build(BuildContext context) => const Text(
    'These models are not trained for gin. Small models that are not '
    'trained for gin play very badly.',
    style: TextStyle(fontSize: 14, color: AppColors.amber),
  );
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.model,
    required this.state,
    required this.added,
    required this.onDownload,
    required this.onDelete,
  });

  final ModelInfo model;
  final ModelState state;

  /// Added by the user or in the local folder: it can be deleted in any
  /// state but [Deleting].
  final bool added;
  final VoidCallback onDownload;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final (status, colour) = switch (state) {
      Installed() => ('Installed', AppColors.teal),
      Downloading(:final fraction) => (
        'Downloading ${(fraction * 100).floor()}%',
        AppColors.amber,
      ),
      Failed(:final message) => ('Failed: $message', AppColors.suitRed),
      NotDownloaded() => ('Not downloaded', AppColors.muted),
      Deleting() => ('Deleting…', AppColors.muted),
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model.label,
                      style: const TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '~${model.approxMb} MB',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (added && state is! Installed && state is! Deleting) ...[
                _button('Delete', onDelete, filled: false),
                const SizedBox(width: 8),
              ],
              _action(),
            ],
          ),
          const SizedBox(height: 10),
          Text(status, style: TextStyle(fontSize: 13, color: colour)),
          if (state case Downloading(:final fraction)) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 6,
                color: AppColors.amber,
                backgroundColor: AppColors.border,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _action() => switch (state) {
    Installed() => _button('Delete', onDelete, filled: false),
    Downloading() => const SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: AppColors.amber,
          ),
        ),
      ),
    ),
    // A local model's file is put on the phone by hand, never downloaded.
    Failed() || NotDownloaded() when model.isLocal => const SizedBox.shrink(),
    Failed() => _button('Retry', onDownload, filled: true),
    NotDownloaded() => _button('Download', onDownload, filled: true),
    Deleting() => const SizedBox.shrink(),
  };

  Widget _button(String text, VoidCallback onTap, {required bool filled}) =>
      Semantics(
        label: '$text ${model.label}',
        button: true,
        excludeSemantics: true,
        child: filled
            ? FilledButton(onPressed: onTap, child: Text(text))
            : OutlinedButton(onPressed: onTap, child: Text(text)),
      );
}
