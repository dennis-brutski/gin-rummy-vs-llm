import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:gin_llm/gin_llm.dart';
import 'package:material_ui/material_ui.dart';

import '../models/bot_catalog.dart';
import '../models/model_catalog.dart';
import '../models/opponent.dart';
import '../models/opponent_roster.dart';
import '../settings.dart';
import 'opponent_sections.dart';
import 'phone_layout.dart';
import 'playing_card.dart';
import 'theme.dart';

/// Home: `New game` (asks for the opponent), `Watch a match`, `Results`,
/// `Models`, the saved game to continue, and the settings sheet. On a phone held
/// sideways, the tiles are flatter and stand beside the title.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.roster,
    required this.settings,
    required this.onPlay,
    required this.onModels,
    required this.onResults,
    required this.onWatch,
    this.continueDetail,
    this.onContinue,
    this.busy,
  });

  /// Who can be picked as the opponent.
  final OpponentRoster roster;
  final Settings settings;

  /// Called with the bot or installed model picked as the opponent.
  final ValueChanged<Opponent> onPlay;
  final VoidCallback onModels;

  final VoidCallback onResults;

  /// Opens the match setup.
  final VoidCallback onWatch;

  /// What the saved game is (`Hand 4 vs …`); null when there is none.
  final String? continueDetail;
  final VoidCallback? onContinue;

  /// What the app is busy with (loading a model), shown under `New game`.
  final String? busy;

  Future<void> _pickOpponent(BuildContext context) =>
      pickOpponent(context, roster: roster, onPlay: onPlay, onModels: onModels);

  @override
  Widget build(BuildContext context) {
    final landscape = isLandscapePhone(context);
    final intro = _intro(context);
    final tiles = _tiles(context, flat: landscape);
    return Scaffold(
      body: SafeArea(
        child: landscape
            ? _sideBySide(intro, tiles)
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [...intro, const SizedBox(height: 20), ...tiles],
                ),
              ),
      ),
    );
  }

  /// [intro] at the left and [tiles] at the right, centred vertically; they
  /// scroll together when they are too high.
  static Widget _sideBySide(List<Widget> intro, List<Widget> tiles) {
    const padding = EdgeInsets.symmetric(horizontal: 20, vertical: 10);
    Widget column(List<Widget> children) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: padding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: math.max(0, constraints.maxHeight - padding.vertical),
          ),
          child: Row(
            children: [
              SizedBox(
                width: math.min(330, constraints.maxWidth * 0.4),
                child: column(intro),
              ),
              const SizedBox(width: 28),
              Expanded(child: column(tiles)),
            ],
          ),
        ),
      ),
    );
  }

  /// The cards, the settings button, the title and the sentence.
  List<Widget> _intro(BuildContext context) => [
    Row(
      children: [
        const Expanded(child: _CardFan()),
        Semantics(
          label: 'Settings',
          button: true,
          excludeSemantics: true,
          child: IconButton(
            onPressed: () => _openSettings(context, settings),
            icon: const Icon(Icons.settings_outlined, color: AppColors.muted),
          ),
        ),
      ],
    ),
    const SizedBox(height: 16),
    Text(
      'Gin Rummy\nvs Local AI',
      style: Theme.of(context).textTheme.headlineMedium
          ?.copyWith(fontSize: 34, fontWeight: FontWeight.w700, height: 1.1),
    ),
    const SizedBox(height: 6),
    const Text(
      'Play gin rummy against AI running on this phone, or watch '
      'two of them play each other.',
      style: TextStyle(fontSize: 15, height: 1.5, color: AppColors.muted),
    ),
  ];

  static Widget _busyText(String text) =>
      Text(text, style: const TextStyle(color: AppColors.teal));

  /// `New game` with what the app is busy with, and the other tiles; [flat]
  /// makes them lower.
  List<Widget> _tiles(BuildContext context, {required bool flat}) => [
    _NewGameCard(flat: flat, onTap: () => _pickOpponent(context)),
    if (busy != null) ...[
      SizedBox(height: flat ? 8 : 10),
      Row(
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
          // In the narrow column a long text wraps.
          if (flat) Expanded(child: _busyText(busy!)) else _busyText(busy!),
        ],
      ),
    ],
    SizedBox(height: flat ? 10 : 16),
    _WideTile(
      icon: Icons.visibility_outlined,
      title: 'Watch a match',
      detail: 'Between bots or language models',
      flat: flat,
      onTap: onWatch,
    ),
    SizedBox(height: flat ? 10 : 12),
    IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _SmallTile(
              icon: Icons.bar_chart_rounded,
              iconColour: AppColors.amber,
              title: 'Results',
              detail: 'Win rates, speed, legal moves',
              flat: flat,
              onTap: onResults,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ListenableBuilder(
              listenable: roster,
              builder: (context, _) => _SmallTile(
                icon: Icons.memory_outlined,
                iconColour: AppColors.teal,
                title: 'Models',
                detail: _onDevice(roster.installedModels),
                flat: flat,
                onTap: onModels,
              ),
            ),
          ),
        ],
      ),
    ),
    if (continueDetail != null) ...[
      SizedBox(height: flat ? 10 : 16),
      _ContinueCard(detail: continueDetail!, flat: flat, onTap: onContinue),
    ],
  ];
}

/// Home's `New game` sheet: asks for the opponent, then plays a bot or an
/// installed model with [onPlay], or opens the models with [onModels] for a
/// model not downloaded yet.
Future<void> pickOpponent(
  BuildContext context, {
  required OpponentRoster roster,
  required ValueChanged<Opponent> onPlay,
  required VoidCallback onModels,
}) async {
  final picked = await showModalBottomSheet<Opponent>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Choose opponent',
              style: TextStyle(
                fontFamily: 'Space Grotesk',
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            OpponentSections(
              roster: roster,
              gap: 10,
              tile: (o, {installed}) => _OpponentTile(
                opponent: o,
                detail: roster.detail(o),
                installed: installed,
                onTap: () => Navigator.of(sheet).pop(o),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (picked == null) return;
  // Asked again: a download may have ended while the sheet was open.
  if (roster.canPlay(picked)) {
    onPlay(picked);
  } else {
    onModels();
  }
}

/// How many [models] are on the phone and their size.
String _onDevice(List<ModelInfo> models) {
  if (models.isEmpty) return 'None on device';
  final mb = models.fold(0, (sum, m) => sum + m.approxMb);
  final size = mb >= 1000 ? '${(mb / 1000).toStringAsFixed(1)} GB' : '$mb MB';
  return '${models.length} on device · $size';
}

Future<void> _openSettings(BuildContext context, Settings settings) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    // As tall as the settings need; they scroll on a short screen.
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheet) => SafeArea(
      child: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Settings',
                style: TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              _SettingSwitch(
                title: 'Show reasons live',
                subtitle:
                    'Not available yet: the bots and the trained model give no '
                    'reasons',
                value: settings.showReasoningLive,
                onChanged: null,
              ),
              _SettingSwitch(
                title: 'Show cards the opponent took',
                subtitle:
                    'What it picked up from the discard pile in this hand',
                value: settings.showTakenCards,
                onChanged: (v) => settings.showTakenCards = v,
              ),
              const SizedBox(height: 16),
              const Text(
                'Model answers',
                style: TextStyle(fontSize: 13, color: AppColors.muted),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final (mode, label) in const [
                    (AnswerMode.jsonReason, 'With reason'),
                    (AnswerMode.jsonAction, 'Action only'),
                  ]) ...[
                    Expanded(
                      child: _Choice(
                        label: label,
                        selected: settings.mode == mode,
                        onTap: () => settings.mode = mode,
                      ),
                    ),
                    if (mode == AnswerMode.jsonReason)
                      const SizedBox(width: 10),
                  ],
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                'Coach',
                style: TextStyle(fontSize: 13, color: AppColors.muted),
              ),
              const SizedBox(height: 4),
              _SettingSwitch(
                title: 'Review after each hand',
                subtitle:
                    'How much the cards and your moves changed your chance to '
                    'win',
                value: settings.reviewHands,
                onChanged: (v) => settings.reviewHands = v,
              ),
              _SettingSwitch(
                title: "Show opponent's guess",
                subtitle: 'How likely the opponent thinks you hold each card',
                value: settings.showGuess,
                onChanged: (v) => settings.showGuess = v,
              ),
              _SettingSwitch(
                title: "Show a bot's moves",
                subtitle:
                    'The best move is marked. After some seconds of thinking, '
                    'the best moves show your chance to win the game',
                value: settings.showNeuralMoves,
                onChanged: (v) => settings.showNeuralMoves = v,
              ),
              _MovesBotRows(settings: settings),
              const SizedBox(height: 16),
              _LicencesRow(
                onTap: () => showLicensePage(
                  context: context,
                  applicationName: 'Gin Rummy vs Local AI',
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The last row of the settings sheet: opens the licences of the app and of
/// everything it brings along.
class _LicencesRow extends StatelessWidget {
  const _LicencesRow({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Licences',
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: const Row(
            children: [
              Expanded(child: Text('Licences', style: TextStyle(fontSize: 15))),
              Icon(Icons.chevron_right_rounded, color: AppColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

/// A row of the settings sheet: [title] over a muted [subtitle], and a
/// switch; tapping anywhere on the row flips it.
class _SettingSwitch extends StatelessWidget {
  const _SettingSwitch({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;

  /// Null greys the row out.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final onTap = onChanged == null ? null : () => onChanged(!value);
    return Semantics(
      label: onTap == null ? '$title, $subtitle' : title,
      toggled: value,
      button: true,
      enabled: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Opacity(
          opacity: onTap == null ? 0.4 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 15)),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: value,
                  activeThumbColor: AppColors.amber,
                  onChanged: onChanged,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The bots that can think about the player's moves, one of them picked;
/// greyed out while [Settings.showNeuralMoves] is off.
class _MovesBotRows extends StatelessWidget {
  const _MovesBotRows({required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    final enabled = settings.showNeuralMoves;
    return Semantics(
      role: SemanticsRole.radioGroup,
      container: true,
      explicitChildNodes: true,
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (bot, detail, level3) in const [
              (level3Bot, 'Thinks longer', true),
              (
                level2Bot,
                'Answers faster. The review uses Level 3 and may disagree',
                false,
              ),
            ])
              _RadioRow(
                title: bot.label,
                subtitle: detail,
                picked: settings.level3Moves == level3,
                onTap: enabled ? () => settings.level3Moves = level3 : null,
              ),
          ],
        ),
      ),
    );
  }
}

/// A row of the settings sheet that belongs to the switch above it: a radio
/// dot, then [title] over a muted [subtitle]. Disabled when [onTap] is null.
class _RadioRow extends StatelessWidget {
  const _RadioRow({
    required this.title,
    required this.subtitle,
    required this.picked,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$title, $subtitle',
      inMutuallyExclusiveGroup: true,
      checked: picked,
      enabled: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.only(left: 12, top: 6, bottom: 6),
            child: Row(
              children: [
                _RadioDot(picked: picked),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 15)),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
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
    );
  }
}

/// A ring, with a dot in it when [picked].
class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.picked});

  final bool picked;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: picked ? AppColors.amber : AppColors.muted,
          width: 2,
        ),
      ),
      child: picked
          ? const SizedBox.square(
              dimension: 10,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.amber,
                ),
              ),
            )
          : null,
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(14);
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      excludeSemantics: true,
      child: Material(
        color: selected ? AppColors.amber : AppColors.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected ? AppColors.amber : AppColors.border,
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: SizedBox(
            height: 44,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: selected ? AppColors.onAmber : AppColors.text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A♠, K♥ and a card back, fanned; decoration only.
class _CardFan extends StatelessWidget {
  const _CardFan();

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Row(
        children: [
          Transform.rotate(
            angle: -0.14,
            child: PlayingCard(card: engine.Card.parse('A♠'), width: 34),
          ),
          const SizedBox(width: 6),
          PlayingCard(card: engine.Card.parse('K♥'), width: 34),
          const SizedBox(width: 6),
          Transform.rotate(
            angle: 0.14,
            child: const PlayingCard(card: null, faceUp: false, width: 34),
          ),
        ],
      ),
    );
  }
}

class _NewGameCard extends StatelessWidget {
  const _NewGameCard({required this.flat, required this.onTap});

  final bool flat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(22);
    return Semantics(
      label: 'New game',
      button: true,
      excludeSemantics: true,
      child: Material(
        color: AppColors.amber,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 20,
              vertical: flat ? 12 : 20,
            ),
            child: const Row(
              children: [
                Expanded(
                  child: Text(
                    'New game',
                    style: TextStyle(
                      fontFamily: 'Space Grotesk',
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AppColors.onAmber,
                    ),
                  ),
                ),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 24,
                  color: AppColors.onAmber,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WideTile extends StatelessWidget {
  const _WideTile({
    required this.icon,
    required this.title,
    required this.detail,
    required this.flat,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String detail;
  final bool flat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(22);
    return Semantics(
      label: title,
      button: true,
      excludeSemantics: true,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 20,
              vertical: flat ? 8 : 18,
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.teal.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, size: 22, color: AppColors.teal),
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
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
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
    );
  }
}

class _SmallTile extends StatelessWidget {
  const _SmallTile({
    required this.icon,
    required this.iconColour,
    required this.title,
    required this.detail,
    required this.flat,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColour;
  final String title;
  final String detail;

  /// Puts the icon beside the title, not above it.
  final bool flat;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(20);
    final mark = Icon(icon, size: 22, color: iconColour);
    final name = Text(
      title,
      style: const TextStyle(
        fontFamily: 'Space Grotesk',
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
    );
    return Semantics(
      label: '$title, $detail',
      button: true,
      excludeSemantics: true,
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: flat ? 10 : 16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (flat)
                  Row(
                    children: [
                      mark,
                      const SizedBox(width: 10),
                      Expanded(child: name),
                    ],
                  )
                else ...[
                  mark,
                  const SizedBox(height: 10),
                  name,
                ],
                const SizedBox(height: 4),
                Text(
                  detail,
                  style: const TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({
    required this.detail,
    required this.flat,
    required this.onTap,
  });

  final String detail;
  final bool flat;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    return Semantics(
      label: 'Continue game, $detail',
      button: true,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 16,
              vertical: flat ? 8 : 14,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'CONTINUE GAME',
                  style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 1,
                    color: AppColors.muted,
                  ),
                ),
                const SizedBox(height: 4),
                Text(detail, style: const TextStyle(fontSize: 15)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OpponentTile extends StatelessWidget {
  const _OpponentTile({
    required this.opponent,
    required this.detail,
    required this.onTap,
    required this.installed,
  });

  final Opponent opponent;
  final String detail;
  final VoidCallback onTap;

  /// Whether the model is on the phone; null for a bot.
  final bool? installed;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(18);
    final onPhone = installed == true;
    final badge = switch (installed) {
      null => null,
      true => 'Installed',
      false => 'Not downloaded',
    };
    return Semantics(
      label: opponentLabel(opponent, badge: badge),
      button: true,
      excludeSemantics: true,
      child: Material(
        color: AppColors.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.teal.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    installed == null
                        ? Icons.smart_toy_outlined
                        : Icons.memory_outlined,
                    size: 22,
                    color: AppColors.teal,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: OpponentText(
                    opponent: opponent,
                    detail: detail,
                    trailing: badge == null
                        ? null
                        : Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: onPhone
                                  ? AppColors.teal.withValues(alpha: 0.15)
                                  : Colors.transparent,
                              border: Border.all(
                                color: onPhone
                                    ? AppColors.teal
                                    : AppColors.border,
                              ),
                            ),
                            child: Text(
                              badge,
                              style: TextStyle(
                                fontSize: 12,
                                color: onPhone
                                    ? AppColors.teal
                                    : AppColors.muted,
                              ),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
