import 'package:material_ui/material_ui.dart';

import '../models/opponent.dart';
import '../models/opponent_roster.dart';
import 'bots_screen.dart';
import 'icon_control.dart';
import 'theme.dart';

/// What a screen reader says for [o]'s tile: name, [badge] (models), then the
/// description.
String opponentLabel(Opponent o, {String? badge}) =>
    [o.label, ?badge, o.description].join(', ');

/// The Bots and Models sections where an opponent is picked. Each has a header
/// that opens and closes it, and a tile for each opponent. Bots start open and
/// Models closed, and without a model there is no Models section. A `?` button
/// beside the Bots header opens [BotsScreen].
class OpponentSections extends StatefulWidget {
  const OpponentSections({
    super.key,
    required this.roster,
    required this.gap,
    required this.tile,
    this.onlyInstalled = false,
    this.seat,
    this.accent,
    this.selected,
  });

  final OpponentRoster roster;

  /// Leaves out the models that must be downloaded first.
  final bool onlyInstalled;

  /// The space between the headers and tiles.
  final double gap;

  /// The tile of an opponent; `installed` is null for a bot.
  final Widget Function(Opponent opponent, {bool? installed}) tile;

  /// Whose opponent is picked, said by a screen reader before a section's
  /// title.
  final String? seat;

  /// The colour of the picked opponent's name under a closed header.
  final Color? accent;

  /// The picked opponent, if the sections show one.
  final Opponent? selected;

  @override
  State<OpponentSections> createState() => _OpponentSectionsState();
}

/// An opponent and, for a model, whether it is installed.
typedef _Entry = ({Opponent opponent, bool? installed});

class _OpponentSectionsState extends State<OpponentSections> {
  bool _botsOpen = true;
  bool _modelsOpen = false;

  @override
  Widget build(BuildContext context) {
    final roster = widget.roster;
    final models = <_Entry>[
      for (final (:model, :installed) in roster.models)
        if (installed || !widget.onlyInstalled)
          (opponent: model, installed: installed),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: widget.gap,
      children: [
        ..._section(
          'Bots',
          [for (final b in roster.bots) (opponent: b, installed: null)],
          open: _botsOpen,
          onTap: () => setState(() => _botsOpen = !_botsOpen),
          action: const _BotsHelpButton(),
        ),
        if (models.isNotEmpty)
          ..._section(
            'Models',
            models,
            open: _modelsOpen,
            onTap: () => setState(() => _modelsOpen = !_modelsOpen),
          ),
      ],
    );
  }

  List<Widget> _section(
    String title,
    List<_Entry> entries, {
    required bool open,
    required VoidCallback onTap,
    Widget? action,
  }) {
    final OpponentSections(:seat, :selected) = widget;
    return [
      _SectionHeader(
        title: title,
        label: seat == null ? title : '$seat: $title',
        names: [for (final e in entries) e.opponent.label],
        selected: entries.any((e) => e.opponent == selected)
            ? selected?.label
            : null,
        accent: widget.accent,
        expanded: open,
        onTap: onTap,
        action: action,
      ),
      if (open)
        for (final (:opponent, :installed) in entries)
          widget.tile(opponent, installed: installed),
    ];
  }
}

/// The `?` that opens [BotsScreen].
class _BotsHelpButton extends StatelessWidget {
  const _BotsHelpButton();

  @override
  Widget build(BuildContext context) => IconControl(
    label: botsScreenTitle,
    icon: Icons.question_mark_rounded,
    inBar: true,
    onPressed: () =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => const BotsScreen())),
  );
}

/// The header button of the Bots or Models section where an opponent is
/// picked: [title], how many it has and a chevron. Closed, it shows on one line
/// under it the [selected] name in [accent], or [names] without one. [label]
/// is what a screen reader says before the count and, closed, the selected
/// name.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.names,
    required this.expanded,
    required this.onTap,
    required this.label,
    required this.selected,
    required this.accent,
    this.action,
  });

  final String title;
  final List<String> names;
  final bool expanded;
  final VoidCallback onTap;
  final String label;

  /// The name of the picked opponent when it is in this section.
  final String? selected;
  final Color? accent;

  /// A button at the right of the header, apart from it.
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final pick = expanded || selected == null ? null : 'Selected: $selected';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                label: ['$label, ${names.length}', ?pick].join(', '),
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
            ),
            if (action case final action?) ...[
              const SizedBox(width: 8),
              action,
            ],
          ],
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

/// [opponent]'s name, its description, then [detail] and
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          opponent.label,
          style: const TextStyle(
            fontFamily: 'Space Grotesk',
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppColors.text,
          ),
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
