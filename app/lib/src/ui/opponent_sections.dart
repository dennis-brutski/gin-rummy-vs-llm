import 'package:material_ui/material_ui.dart';

import '../models/opponent.dart';
import 'theme.dart';

/// What a screen reader says for [o]'s tile: name, level (bots) or [badge]
/// (models), then the description.
String opponentLabel(Opponent o, {String? badge}) =>
    [o.label, ?o.level?.label, ?badge, o.description].join(', ');

/// The header button of the Bots or Models section where an opponent is
/// picked: [title], how many it has and a chevron. Closed, it shows on one line
/// under it the [selected] name in [accent], or [names] without one. [label]
/// is what a screen reader says before the count and, closed, the selected
/// name; [title] by default.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    required this.names,
    required this.expanded,
    required this.onTap,
    this.label,
    this.selected,
    this.accent,
  });

  final String title;
  final List<String> names;
  final bool expanded;
  final VoidCallback onTap;
  final String? label;

  /// The name of the picked opponent when it is in this section.
  final String? selected;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final pick = expanded || selected == null ? null : 'Selected: $selected';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: ['${label ?? title}, ${names.length}', ?pick].join(', '),
          button: true,
          expanded: expanded,
          onTap: onTap,
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                children: [
                  Text(
                    title.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 12,
                      letterSpacing: 1,
                      fontWeight: FontWeight.w600,
                      color: AppColors.muted,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${names.length}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.muted,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 22,
                    color: AppColors.muted,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (!expanded)
          ExcludeSemantics(
            // The header's label says the pick already.
            excluding: pick != null,
            child: Text(
              pick ?? names.join(', '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: pick == null ? AppColors.muted : accent,
              ),
            ),
          ),
      ],
    );
  }
}

/// [o]'s name with its level chip, its description, then [detail] and
/// [trailing] (a model's badge) on the last line.
class OpponentText extends StatelessWidget {
  const OpponentText({
    super.key,
    required this.opponent,
    required this.detail,
    this.trailing,
  });

  final Opponent opponent;
  final String detail;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final level = opponent.level;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                opponent.label,
                style: const TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.text,
                ),
              ),
            ),
            if (level != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: AppColors.amber.withValues(alpha: 0.15),
                ),
                child: Text(
                  level.label,
                  style: const TextStyle(fontSize: 11, color: AppColors.amber),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          opponent.description,
          style: const TextStyle(
            fontSize: 13,
            height: 1.4,
            color: AppColors.text,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Flexible(
              child: Text(
                detail,
                style: const TextStyle(fontSize: 12, color: AppColors.muted),
              ),
            ),
            if (trailing case final trailing?) ...[
              const SizedBox(width: 8),
              trailing,
            ],
          ],
        ),
      ],
    );
  }
}
