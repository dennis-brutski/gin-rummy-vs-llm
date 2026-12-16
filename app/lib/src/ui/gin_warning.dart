import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Asks before a discard that passes up a gin: true for gin, false to
/// discard anyway, null when closed without a choice.
Future<bool?> confirmPassGin(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (dialog) => AlertDialog(
    backgroundColor: AppColors.surface,
    title: const Text('Gin is possible'),
    content: const Text('You can go gin with this card. Discard anyway?'),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(dialog).pop(false),
        child: const Text('Discard'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(dialog).pop(true),
        child: const Text('Gin'),
      ),
    ],
  ),
);
