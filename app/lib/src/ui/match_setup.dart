import 'package:material_ui/material_ui.dart';

import '../models/opponent.dart';
import '../models/opponent_roster.dart';
import 'opponent_sections.dart';
import 'screen_back_button.dart';
import 'theme.dart';

/// Picks who plays a watched match: any two of the installed models and the
/// built-in bots, then `Start`.
class MatchSetup extends StatefulWidget {
  const MatchSetup({
    super.key,
    required this.roster,
    required this.onStart,
    required this.onModels,
    this.busy,
  });

  /// Who can play.
  final OpponentRoster roster;

  /// What the app is busy with (loading a model) after `Start`; shown above
  /// `Start`, which is disabled meanwhile.
  final String? busy;

  /// Called with seat 1's and seat 2's players.
  final void Function(Opponent first, Opponent second) onStart;

  /// Opens Models, offered when no model is installed.
  final VoidCallback onModels;

  @override
  State<MatchSetup> createState() => _MatchSetupState();
}

class _MatchSetupState extends State<MatchSetup> {
  final _picks = <Opponent?>[null, null];

  /// Per seat, whether its Bots and its Models sections are open; kept while
  /// the screen is open.
  final _botsOpen = [true, true];
  final _modelsOpen = [false, false];

  @override
  Widget build(BuildContext context) {
    final roster = widget.roster;
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: roster,
          builder: (context, _) {
            final models = roster.installedModels;
            final (first, second) = roster.matchPlayers(_picks[0], _picks[1]);
            final busy = widget.busy;
            final canStart = busy == null;
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const _Header(),
                  const SizedBox(height: 16),
                  if (models.isEmpty)
                    Expanded(child: _NoModels(onModels: widget.onModels))
                  else ...[
                    Expanded(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final seat in [0, 1]) ...[
                              _SeatPicker(
                                seat: seat,
                                roster: roster,
                                botsOpen: _botsOpen[seat],
                                modelsOpen: _modelsOpen[seat],
                                onBots: () => setState(
                                  () => _botsOpen[seat] = !_botsOpen[seat],
                                ),
                                onModels: () => setState(
                                  () => _modelsOpen[seat] = !_modelsOpen[seat],
                                ),
                                selected: seat == 0 ? first : second,
                                onPick: (o) => setState(() => _picks[seat] = o),
                              ),
                              const SizedBox(height: 16),
                            ],
                          ],
                        ),
                      ),
                    ),
                    if (busy != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.teal,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                busy,
                                style: const TextStyle(color: AppColors.teal),
                              ),
                            ),
                          ],
                        ),
                      ),
                    _StartButton(
                      onPressed: canStart
                          ? () => widget.onStart(first, second)
                          : null,
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          const ScreenBackButton(),
          const SizedBox(width: 12),
          const Text(
            'Watch a match',
            style: TextStyle(
              fontFamily: 'Space Grotesk',
              fontWeight: FontWeight.w600,
              fontSize: 18,
              color: AppColors.text,
            ),
          ),
        ],
      ),
    );
  }
}

class _SeatPicker extends StatelessWidget {
  const _SeatPicker({
    required this.seat,
    required this.roster,
    required this.botsOpen,
    required this.modelsOpen,
    required this.onBots,
    required this.onModels,
    required this.selected,
    required this.onPick,
  });

  final int seat;

  /// Its bots and its installed models can be picked.
  final OpponentRoster roster;

  /// Whether each section is open, and what opens or closes it.
  final bool botsOpen;
  final bool modelsOpen;
  final VoidCallback onBots;
  final VoidCallback onModels;

  final Opponent selected;
  final ValueChanged<Opponent> onPick;

  @override
  Widget build(BuildContext context) {
    final accent = seat == 0 ? AppColors.amber : AppColors.teal;
    final name = 'Seat ${seat + 1}';
    List<Widget> section(
      String title,
      List<Opponent> opponents,
      bool open,
      VoidCallback toggle,
    ) => [
      SectionHeader(
        title: title,
        label: '$name: $title',
        names: [for (final o in opponents) o.label],
        selected: opponents.contains(selected) ? selected.label : null,
        accent: accent,
        expanded: open,
        onTap: toggle,
      ),
      const SizedBox(height: 8),
      if (open)
        for (final o in opponents) ...[
          _Choice(
            label: '$name: ${opponentLabel(o)}',
            opponent: o,
            detail: roster.detail(o),
            accent: accent,
            selected: o == selected,
            onTap: () => onPick(o),
          ),
          const SizedBox(height: 8),
        ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(shape: BoxShape.circle, color: accent),
            ),
            const SizedBox(width: 10),
            Text(
              name,
              style: const TextStyle(
                fontFamily: 'Space Grotesk',
                fontWeight: FontWeight.w600,
                fontSize: 15,
                color: AppColors.text,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ...section('Bots', roster.bots, botsOpen, onBots),
        ...section('Models', roster.installedModels, modelsOpen, onModels),
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.opponent,
    required this.detail,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Opponent opponent;
  final String detail;
  final Color accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(16);
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      excludeSemantics: true,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: selected ? accent : AppColors.border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: OpponentText(opponent: opponent, detail: detail),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    selected
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 22,
                    color: selected ? accent : AppColors.muted,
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

class _StartButton extends StatelessWidget {
  const _StartButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Start',
      button: true,
      enabled: onPressed != null,
      excludeSemantics: true,
      child: SizedBox(
        height: 52,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.amber,
            foregroundColor: AppColors.onAmber,
            disabledBackgroundColor: AppColors.border,
            disabledForegroundColor: AppColors.muted,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          child: const Text(
            'Start',
            style: TextStyle(
              fontFamily: 'Space Grotesk',
              fontWeight: FontWeight.w600,
              fontSize: 16,
            ),
          ),
        ),
      ),
    );
  }
}

class _NoModels extends StatelessWidget {
  const _NoModels({required this.onModels});

  final VoidCallback onModels;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Text(
          'Download a model first',
          style: TextStyle(
            fontFamily: 'Space Grotesk',
            fontWeight: FontWeight.w600,
            fontSize: 16,
            color: AppColors.text,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'A match needs at least one model on this phone.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        Semantics(
          label: 'Models',
          button: true,
          excludeSemantics: true,
          child: SizedBox(
            height: 48,
            child: OutlinedButton(
              onPressed: onModels,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.text,
                side: const BorderSide(color: AppColors.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text('Models'),
            ),
          ),
        ),
      ],
    );
  }
}
