import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// What was picked in the table's menu.
enum TableMenuChoice { home, rules, newGame }

/// The table's menu: the hand and the scores, then `Back to home`, `Rules`
/// and `New game`. Null when it is closed without a choice.
Future<TableMenuChoice?> showTableMenu(
  BuildContext context, {
  required int handNo,
  required String opponent,
  required int you,
  required int ai,
}) {
  return showModalBottomSheet<TableMenuChoice>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheet) {
      void pick(TableMenuChoice c) => Navigator.of(sheet).pop(c);
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Hand $handNo vs $opponent',
                style: const TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'You $you, $opponent $ai · game to 100',
                style: const TextStyle(fontSize: 14, color: AppColors.muted),
              ),
              const SizedBox(height: 16),
              _MenuRow(
                icon: Icons.home_outlined,
                colour: AppColors.teal,
                title: 'Back to home',
                detail:
                    'The game is saved. Pick it up again with Continue game.',
                onTap: () => pick(TableMenuChoice.home),
              ),
              const SizedBox(height: 8),
              _MenuRow(
                icon: Icons.menu_book_outlined,
                colour: AppColors.teal,
                title: 'Rules',
                detail: 'How gin rummy is played in this app.',
                onTap: () => pick(TableMenuChoice.rules),
              ),
              const SizedBox(height: 8),
              const Divider(color: AppColors.border, height: 17),
              const SizedBox(height: 8),
              _MenuRow(
                icon: Icons.add_rounded,
                colour: AppColors.amber,
                tile: AppColors.amber.withValues(alpha: 0.16),
                title: 'New game',
                detail: 'Ends this game. You are asked to confirm first.',
                onTap: () => pick(TableMenuChoice.newGame),
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                onPressed: () => Navigator.of(sheet).pop(),
                child: const Text(
                  'Back to the game',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Asks whether to end this game for a new one; true when confirmed.
Future<bool> confirmNewGame(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('End this game?'),
      content: const Text(
        'You go back home and pick the opponent for a new game.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialog).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialog).pop(true),
          child: const Text('End game'),
        ),
      ],
    ),
  );
  return ok ?? false;
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.colour,
    required this.title,
    required this.detail,
    required this.onTap,
    this.tile,
  });

  final IconData icon;
  final Color colour;

  /// The icon tile's colour; a tint of [colour] by default.
  final Color? tile;
  final String title;
  final String detail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Semantics(
      label: '$title, $detail',
      button: true,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: tile ?? colour.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(icon, size: 22, color: colour),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontFamily: 'Space Grotesk',
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          detail,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
