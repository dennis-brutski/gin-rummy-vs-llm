import 'package:material_ui/material_ui.dart';

import '../models/model_catalog.dart';
import '../models/model_downloads.dart';
import 'theme.dart';

/// One row per catalog model: size, state, and Download / Retry / Delete.
class ModelsScreen extends StatelessWidget {
  const ModelsScreen({
    super.key,
    required this.downloads,
    required this.catalog,
  });

  final ModelDownloads downloads;

  /// The models listed.
  final ModelCatalog catalog;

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
          builder: (context, _) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Models run on this phone, on the CPU. Download one to play '
                  'against it.',
                  style: TextStyle(fontSize: 14, color: AppColors.muted),
                ),
                const SizedBox(height: 16),
                for (final m in catalog.models) ...[
                  _ModelRow(
                    model: m,
                    state: downloads.stateOf(m),
                    onDownload: () => downloads.download(m),
                    onDelete: () => _confirmDelete(context, m),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, ModelInfo m) async {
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
          'The ~${m.approxMb} MB file is removed from this phone. You can '
          'download it again later.',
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

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.model,
    required this.state,
    required this.onDownload,
    required this.onDelete,
  });

  final ModelInfo model;
  final ModelState state;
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
    Failed() => _button('Retry', onDownload, filled: true),
    NotDownloaded() => _button('Download', onDownload, filled: true),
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
