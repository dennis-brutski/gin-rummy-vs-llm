import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../models/bot_catalog.dart';
import '../models/model_catalog.dart';
import '../models/model_downloads.dart';
import '../models/opponent.dart';
import '../models/opponent_roster.dart';
import 'screen_back_button.dart';
import 'theme.dart';

/// Picks who plays a watched match: any two of the installed models and the
/// built-in bots, then `Start`.
class MatchSetup extends StatefulWidget {
  const MatchSetup({
    super.key,
    required this.downloads,
    required this.catalog,
    required this.onStart,
    required this.onModels,
    this.mode = AnswerMode.jsonReason,
    this.busy,
  });

  final ModelDownloads downloads;

  /// The models offered.
  final ModelCatalog catalog;

  /// The app's answer mode: models that play without reasons under it say
  /// so.
  final AnswerMode mode;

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

  /// Who can play now, as the roster lists them: the bots first.
  List<Opponent> get _installed => [
    for (final (:opponent, :installed) in opponentRoster(
      widget.catalog,
      widget.downloads.installed,
    ))
      if (installed) opponent,
  ];

  /// The seat's player: the user's pick unless it is a model no longer
  /// installed, else the first installed model for seat 1 and the second for
  /// seat 2, or the Greedy bot without one.
  Opponent _player(int seat, List<Opponent> installed) {
    final pick = _picks[seat];
    if (pick != null && installed.contains(pick)) return pick;
    return installed.whereType<ModelInfo>().elementAtOrNull(seat) ?? greedyBot;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([widget.downloads, widget.catalog]),
          builder: (context, _) {
            final installed = _installed;
            final models = installed.whereType<ModelInfo>();
            final players = [_player(0, installed), _player(1, installed)];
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
                      child: ListView(
                        children: [
                          for (final seat in [0, 1]) ...[
                            _SeatPicker(
                              seat: seat,
                              opponents: [
                                ...models,
                                ...installed.where((o) => o is! ModelInfo),
                              ],
                              mode: widget.mode,
                              selected: players[seat],
                              onPick: (o) => setState(() => _picks[seat] = o),
                            ),
                            const SizedBox(height: 16),
                          ],
                        ],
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
                          ? () => widget.onStart(players[0], players[1])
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
    required this.opponents,
    required this.mode,
    required this.selected,
    required this.onPick,
  });

  final int seat;

  /// Who can be picked, in this order.
  final List<Opponent> opponents;
  final AnswerMode mode;
  final Opponent selected;
  final ValueChanged<Opponent> onPick;

  @override
  Widget build(BuildContext context) {
    final accent = seat == 0 ? AppColors.amber : AppColors.teal;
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
              'Seat ${seat + 1}',
              style: const TextStyle(
                fontFamily: 'Space Grotesk',
                fontWeight: FontWeight.w600,
                fontSize: 15,
                color: AppColors.text,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final o in opponents) ...[
          _Choice(
            label: 'Seat ${seat + 1}: ${o.label}',
            name: o.label,
            detail: opponentDetail(o, mode),
            accent: accent,
            selected: o == selected,
            onTap: () => onPick(o),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.name,
    required this.detail,
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String name;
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
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontFamily: 'Space Grotesk',
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                            color: AppColors.text,
                          ),
                        ),
                        Text(
                          detail,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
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
