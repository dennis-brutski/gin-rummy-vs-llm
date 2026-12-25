import 'package:material_ui/material_ui.dart';

import '../game/game_steps.dart';
import 'theme.dart';

/// Asks which of the [hands] of a game to show; the one at index [shown] is
/// marked. [names] are the players by seat, [seats] the order their scores
/// are listed in. Players of the same name are told apart by their seat. Null
/// when closed without choosing.
Future<ReplayHand?> showHandList(
  BuildContext context, {
  required List<ReplayHand> hands,
  required int shown,
  required List<String> names,
  required List<int> seats,
}) => showModalBottomSheet<ReplayHand>(
  context: context,
  backgroundColor: AppColors.surface,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
  ),
  builder: (sheet) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Choose a hand',
            style: TextStyle(
              fontFamily: 'Space Grotesk',
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          for (final (i, hand) in hands.indexed) ...[
            if (i > 0) const SizedBox(height: 8),
            _HandRow(
              title: 'Hand ${hand.number}',
              outcome: _outcome(hand, _distinct(names)),
              score: [
                for (final seat in seats)
                  '${_distinct(names)[seat]} ${hand.last.scores[seat]}',
              ].join(', '),
              shown: i == shown,
              onTap: () => Navigator.of(sheet).pop(hand),
            ),
          ],
        ],
      ),
    ),
  ),
);

/// The [names] by seat, with the seat added when both are the same.
List<String> _distinct(List<String> names) => names[0] == names[1]
    ? [for (final (i, name) in names.indexed) '$name (seat ${i + 1})']
    : names;

/// `You won 7`, `You won 31 and the game` or `Draw`.
String _outcome(ReplayHand hand, List<String> names) {
  final result = hand.result;
  if (result == null) return 'Not finished';
  final winner = result.winner;
  if (winner == null) return 'Draw';
  return '${names[winner]} won ${result.points}'
      '${hand.endsGame ? ' and the game' : ''}';
}

class _HandRow extends StatelessWidget {
  const _HandRow({
    required this.title,
    required this.outcome,
    required this.score,
    required this.shown,
    required this.onTap,
  });

  final String title;
  final String outcome;
  final String score;
  final bool shown;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(14);
    return Semantics(
      label: '$title, $outcome, $score',
      button: true,
      selected: shown,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: shown
            ? AppColors.amber.withValues(alpha: 0.12)
            : AppColors.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: shown ? AppColors.amber : AppColors.border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 64,
                    maxWidth: 100,
                  ),
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontFamily: 'Space Grotesk',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(outcome, style: const TextStyle(fontSize: 14)),
                      const SizedBox(height: 2),
                      Text(
                        score,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (shown)
                  const Icon(
                    Icons.check_rounded,
                    size: 22,
                    color: AppColors.amber,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
