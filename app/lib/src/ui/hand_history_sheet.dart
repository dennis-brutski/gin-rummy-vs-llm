import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import 'hand_history.dart';
import 'suit_mark.dart';
import 'theme.dart';

/// Shows the moves of [controller]'s current hand, newest first, in a tall
/// sheet that follows the game while it is open. [you] is your seat,
/// [opponent] the other seat's name. The opponent's reasons are shown only
/// with [showReasons], as they may name the opponent's cards; with
/// [noReasons] as well, the opponent is a model that gives none, and the
/// sheet says so once instead.
Future<void> showHandHistory(
  BuildContext context, {
  required GameController controller,
  required int you,
  required String opponent,
  required bool showReasons,
  bool noReasons = false,
}) => showModalBottomSheet<void>(
  context: context,
  backgroundColor: AppColors.surface,
  isScrollControlled: true,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
  ),
  builder: (context) => SizedBox(
    height: MediaQuery.sizeOf(context).height - 96,
    child: ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _HandHistorySheet(
        handNo: controller.state.handNo,
        rows: handHistory(controller.steps),
        you: you,
        opponent: opponent,
        showReasons: showReasons,
        noReasons: noReasons,
      ),
    ),
  ),
);

/// Said where an opponent's reasons would be shown when it is a model that
/// plays without reasons.
const noReasonsNote = 'This model plays without reasons.';

class _HandHistorySheet extends StatelessWidget {
  const _HandHistorySheet({
    required this.handNo,
    required this.rows,
    required this.you,
    required this.opponent,
    required this.showReasons,
    required this.noReasons,
  });

  final int handNo;
  final List<HistoryRow> rows;
  final int you;
  final String opponent;
  final bool showReasons;
  final bool noReasons;

  @override
  Widget build(BuildContext context) {
    final reasons = showReasons && !noReasons;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Hand $handNo so far',
                      style: const TextStyle(
                        fontFamily: 'Space Grotesk',
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      reasons
                          ? "Newest first · $opponent's reasons shown"
                          : 'Newest first',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.muted,
                      ),
                    ),
                    if (showReasons && noReasons)
                      const Text(
                        noReasonsNote,
                        style: TextStyle(fontSize: 13, color: AppColors.muted),
                      ),
                  ],
                ),
              ),
              SizedBox(
                width: 44,
                height: 44,
                child: IconButton(
                  tooltip: 'Close',
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.close_rounded, size: 22),
                  color: AppColors.text,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AppColors.border),
        Expanded(
          child: rows.isEmpty
              ? const Center(
                  child: Text(
                    'No moves yet.',
                    style: TextStyle(fontSize: 14, color: AppColors.muted),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 20, 24),
                  itemCount: rows.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (_, i) {
                    final row = rows[i];
                    final mine = row.seat == you;
                    return _Row(
                      row: row,
                      who: mine ? 'You' : opponent,
                      mine: mine,
                      reason: reasons && !mine ? row.reason : null,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// One turn: its number, who moved, what happened and maybe why.
class _Row extends StatelessWidget {
  const _Row({
    required this.row,
    required this.who,
    required this.mine,
    required this.reason,
  });

  final HistoryRow row;
  final String who;
  final bool mine;
  final String? reason;

  @override
  Widget build(BuildContext context) {
    final reason = this.reason;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 24,
          child: Text(
            '${row.number}',
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontFamily: 'Space Grotesk',
              fontSize: 13,
              height: 1.5,
              color: AppColors.muted,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                container: true,
                label: '${row.number}. $who: ${row.text}',
                excludeSemantics: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      who.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: mine ? AppColors.amber : AppColors.teal,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        children: [
                          for (final p in row.parts)
                            if (p is engine.Card)
                              WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: CardChip(card: p),
                              )
                            else
                              TextSpan(text: '$p'),
                        ],
                      ),
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.5,
                        color: AppColors.text,
                      ),
                    ),
                  ],
                ),
              ),
              if (reason != null)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.ground,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    reason,
                    style: const TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: AppColors.muted,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A card in running text: a small cream chip with the rank and the suit
/// drawn as a shape, red or black.
class CardChip extends StatelessWidget {
  const CardChip({super.key, required this.card});

  final engine.Card card;

  @override
  Widget build(BuildContext context) {
    final color = suitColor(card.suit);
    return Semantics(
      label: card.toString(),
      excludeSemantics: true,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: AppColors.cardFace,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              cardRank(card),
              style: TextStyle(
                fontFamily: 'Space Grotesk',
                fontSize: 14,
                fontWeight: FontWeight.w700,
                height: 1.2,
                color: color,
              ),
            ),
            const SizedBox(width: 2),
            SuitMark(suit: card.suit, color: color, size: 12),
          ],
        ),
      ),
    );
  }
}
