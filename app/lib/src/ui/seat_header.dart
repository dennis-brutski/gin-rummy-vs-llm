import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'hand_parts.dart';
import 'playing_card.dart';
import 'thinking_chip.dart';
import 'theme.dart';

/// A seat's name and score, its face-down cards (when given), a teal
/// `Thinking 1.2s` chip in their place while it decides, (when given) the
/// cards it has [taken] and its last reason, or else a muted [note] in its
/// place.
class SeatHeader extends StatelessWidget {
  const SeatHeader({
    super.key,
    required this.name,
    required this.score,
    this.isAi = true,
    this.thinking,
    this.reason,
    this.note,
    this.cards,
    this.taken,
    this.spare = 0,
  });

  final String name;
  final int score;
  final bool isAi;

  /// How long the seat has been deciding; null when it is not.
  final Duration? thinking;
  final String? reason;

  /// Said, muted, where the reason would be while there is none.
  final String? note;

  /// How many face-down cards to show at the right; null shows none.
  final int? cards;

  /// The cards it took from the discard pile; null shows no line for them.
  /// Where the height is short, the reason gets shorter first, down to a line;
  /// then they scroll. Their first line comes before the reason.
  final Widget? taken;

  /// How much of the height it may have with [taken] is better left free: only
  /// the cards and the first line of the reason take it.
  final double spare;

  static const double _takenGap = 8;

  /// The height of a line of the [taken] cards.
  static const double _takenLine = 26;

  /// The least height that shows one line of the [taken] cards: the box's
  /// padding and border, its title and the line.
  static double leastHeightWithTaken(BuildContext context) {
    final title = MediaQuery.textScalerOf(context).scale(16 + 12) * 1.45;
    return 2 * (8 + 1) +
        math.max(title, cardHeight(28)) +
        _takenGap +
        _takenLine;
  }

  /// The height of a line of the reason or the note, rounded up; none without
  /// either.
  double _reasonLine(BuildContext context) =>
      (reason ?? '').isEmpty && note == null
      ? 0
      : MediaQuery.textScalerOf(context).scale(12) * 1.45;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: thinking == null ? AppColors.border : AppColors.teal,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SeatTitle(
            name: name,
            score: score,
            isAi: isAi,
            thinking: thinking,
            cards: cards,
          ),
          if (taken case final taken?) ...[
            const SizedBox(height: _takenGap),
            Flexible(
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    _takenAndReason(context, taken, constraints.maxHeight),
              ),
            ),
          ] else
            SeatReason(reason: reason, note: note),
        ],
      ),
    );
  }

  /// [taken] and below it the reason or the note, at most [height] high.
  Widget _takenAndReason(BuildContext context, Widget taken, double height) {
    final line = _reasonLine(context);
    final forReason = line == 0 ? 0.0 : SeatReason.gap + line;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: math.max(_takenLine, height - forReason),
          ),
          child: _Scrolling(taken),
        ),
        if (line > 0)
          Flexible(
            child: LayoutBuilder(
              builder: (context, left) {
                if (left.maxHeight < forReason) return const SizedBox();
                final lines = (left.maxHeight - spare - SeatReason.gap) / line;
                return SeatReason(
                  reason: reason,
                  note: note,
                  maxLines: lines < 2 ? 1 : null,
                );
              },
            ),
          ),
      ],
    );
  }
}

/// [child], with a scrollbar that shows as long as it is higher than its place.
class _Scrolling extends StatefulWidget {
  const _Scrolling(this.child);

  final Widget child;

  @override
  State<_Scrolling> createState() => _ScrollingState();
}

class _ScrollingState extends State<_Scrolling> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawScrollbar(
    controller: _controller,
    thumbVisibility: true,
    thumbColor: AppColors.teal,
    thickness: 3,
    radius: const Radius.circular(2),
    child: SingleChildScrollView(controller: _controller, child: widget.child),
  );
}

/// The line of a [SeatHeader]: the seat's icon, name, [score], and its
/// face-down cards or the `Thinking 1.2s` chip at the right end.
///
/// Without a [score] there is no line for it, and the cards or the chip
/// follow right after the name.
class SeatTitle extends StatelessWidget {
  const SeatTitle({
    super.key,
    required this.name,
    this.score,
    this.isAi = true,
    this.thinking,
    this.cards,
  });

  final String name;
  final int? score;
  final bool isAi;
  final Duration? thinking;
  final int? cards;

  @override
  Widget build(BuildContext context) {
    final accent = isAi ? AppColors.teal : AppColors.amber;
    final score = this.score;
    final thinking = this.thinking;
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accent.withValues(alpha: 0.4)),
          ),
          child: Icon(
            isAi ? Icons.smart_toy_outlined : Icons.person_outline,
            size: 20,
            color: accent,
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          fit: score == null ? FlexFit.loose : FlexFit.tight,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                  color: AppColors.text,
                ),
              ),
              if (score != null)
                Text(
                  'Score $score',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: AppColors.muted),
                ),
            ],
          ),
        ),
        if (score == null) const SizedBox(width: 12),
        if (thinking != null)
          ThinkingChip(thinking)
        else if (cards case final n? when n > 0)
          _FaceDownCards(count: n),
      ],
    );
  }
}

/// A seat's last [reason], or else the muted [note], [gap] below what is
/// above it; nothing without either. At most [maxLines] long, by default 2
/// for a reason and 1 for a note.
class SeatReason extends StatelessWidget {
  const SeatReason({super.key, this.reason, this.note, this.maxLines});

  final String? reason;
  final String? note;
  final int? maxLines;

  static const double gap = 6;

  @override
  Widget build(BuildContext context) {
    final reason = this.reason;
    final note = this.note;
    final Widget text;
    if (reason != null && reason.isNotEmpty) {
      text = Text(
        '“$reason”',
        maxLines: maxLines ?? 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 12,
          fontStyle: FontStyle.italic,
          color: AppColors.teal,
        ),
      );
    } else if (note != null) {
      text = Text(
        note,
        maxLines: maxLines ?? 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: AppColors.muted),
      );
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: gap),
      child: text,
    );
  }
}

/// A seat's cards, face down, 28 wide and 10 apart.
class _FaceDownCards extends StatelessWidget {
  const _FaceDownCards({required this.count});

  final int count;

  static const double _w = 28;
  static const double _step = 10;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: _w + _step * (count - 1),
      height: cardHeight(_w),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < count; i++)
            Positioned(
              left: i * _step,
              // PlayingCard leaves room above for lifting; the card shows
              // below it.
              top: -cardLift,
              child: const PlayingCard(card: null, faceUp: false, width: _w),
            ),
        ],
      ),
    );
  }
}
