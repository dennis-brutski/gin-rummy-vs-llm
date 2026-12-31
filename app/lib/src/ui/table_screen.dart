import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show precisionErrorTolerance;
import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../game/hand_arrangement.dart';
import '../game/hand_reviewer.dart';
import '../game/table_insights.dart';
import '../game/table_session.dart';
import '../models/move_chances.dart';
import '../settings.dart';
import 'arranged_hand.dart';
import 'gin_warning.dart';
import 'hand_history_sheet.dart';
import 'hand_parts.dart';
import 'knock_sheet.dart';
import 'move_chance_chip.dart';
import 'phone_layout.dart';
import 'playing_card.dart';
import 'rules_screen.dart';
import 'seat_header.dart';
import 'table_menu.dart';
import 'table_side_column.dart';
import 'taken_cards.dart';
import 'theme.dart';
import 'thinking_chip.dart';

/// The table for a game against a bot or an LLM: scores, the opponent's
/// seat, stock and discard pile, your hand and the actions you may take. On a
/// phone held sideways the piles stand between the texts and the actions, and
/// your hand is one row.
///
/// Your hand is in your own order ([HandArrangement]): you can move cards
/// at any time, also while the opponent decides. Only
/// [GameController.humanLegal] actions are offered. The end of a hand is the
/// caller's to handle.
///
/// [controller], [settings], [insights] and [reviewer] stay the same objects
/// while this widget lives: another game is another table. Changes inside
/// [settings] show at once.
class TableScreen extends StatefulWidget {
  const TableScreen({
    super.key,
    required this.controller,
    required this.settings,
    this.insights,
    this.reviewer,
    this.onNewGame,
  });

  final GameController controller;

  /// What the table shows besides the game.
  final Settings settings;

  /// The guess and the Level 1 bot's chances on the chips, for [controller] and
  /// [settings]; the caller disposes it. By default the table makes its own.
  final TableInsights? insights;

  /// Waits while the thinking bot looks at your moves.
  final HandReviewer? reviewer;

  /// Called after the menu's `New game` is confirmed and the table is left.
  final VoidCallback? onNewGame;

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  late final TableSession _session;

  /// [TableScreen.insights], or the table's own.
  late final TableInsights _insights;

  final _stockKey = GlobalKey();
  final _discardKey = GlobalKey();

  GameController get _c => widget.controller;

  int get _you => _session.you;

  int get _ai => _session.opponentSeat;

  @override
  void initState() {
    super.initState();
    _insights =
        widget.insights ??
        TableInsights(controller: _c, settings: widget.settings);
    _insights.addListener(_changed);
    _insights.addListener(_holdReviews);
    _holdReviews();
    widget.settings.addListener(_changed);
    _session = TableSession(
      controller: _c,
      askKnock: (q) => showKnockSheet(
        context,
        choices: q.choices,
        onTable: q.onTable,
        seen: q.seen,
      ),
      askPassGin: () => confirmPassGin(context),
    )..addListener(_changed);
    unawaited(_c.start());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The screen is new or was turned: once it is laid out, tell the hand
    // where the discard pile is now.
    MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void dispose() {
    _insights.removeListener(_changed);
    _insights.removeListener(_holdReviews);
    widget.reviewer?.release(this);
    if (widget.insights == null) _insights.dispose();
    widget.settings.removeListener(_changed);
    _session.dispose();
    super.dispose();
  }

  void _holdReviews() => _insights.lookingAhead
      ? widget.reviewer?.hold(this)
      : widget.reviewer?.release(this);

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Opens the menu and does what is picked there: leave the table (the
  /// game stays saved), show the rules, or, once confirmed, leave for a new
  /// game.
  Future<void> _menu() async {
    final s = _c.state;
    final choice = await showTableMenu(
      context,
      handNo: s.handNo,
      opponent: _c.seats[_ai].participant.label,
      you: s.scores[_you],
      ai: s.scores[_ai],
    );
    if (!mounted || choice == null) return;
    final nav = Navigator.of(context);
    switch (choice) {
      case TableMenuChoice.home:
        nav.pop();
      case TableMenuChoice.rules:
        unawaited(
          nav.push(
            MaterialPageRoute<void>(builder: (_) => const RulesScreen()),
          ),
        );
      case TableMenuChoice.newGame:
        if (!await confirmNewGame(context) || !mounted) return;
        nav.pop();
        widget.onNewGame?.call();
    }
  }

  /// The pile the card drawn this turn came from.
  Rect? _drawnFrom(engine.GameState s) {
    if (s.history.isEmpty || s.history.last.seat != _you) return null;
    return switch (s.history.last.action) {
      engine.DrawStock() => _rectOf(_stockKey),
      engine.TakeDiscard() || engine.TakeUpcard() => _rectOf(_discardKey),
      _ => null,
    };
  }

  static Rect? _rectOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final settings = widget.settings;
    final s = _c.state;
    final ai = _c.seats[_ai].participant;
    final reason = settings.showReasoningLive
        ? _c.lastDecision[_ai]?.reason
        : null;
    final noReasons =
        settings.showReasoningLive && ai.playsWithoutReasons(settings.mode);
    final media = MediaQuery.of(context);
    final landscape = isLandscapePhone(context);
    final safeHeight =
        media.size.height - media.padding.top - media.padding.bottom;
    final cardWidth = safeHeight >= (landscape ? 380 : 700) ? 72.0 : 56.0;
    final moveChances = _insights.moveChances;
    final thinking = _c.thinkingSeat == _ai ? _c.thinkingFor : null;
    final topBar = _TopBar(
      you: s.scores[_you],
      ai: s.scores[_ai],
      opponent: landscape
          ? SeatTitle(
              name: ai.label,
              thinking: thinking,
              cards: s.hands[_ai].length,
            )
          : null,
      onMenu: _menu,
      onHistory: () => showHandHistory(
        context,
        controller: _c,
        you: _you,
        opponent: ai.label,
        showReasons: settings.showReasoningLive,
        noReasons: noReasons,
      ),
    );
    final note = noReasons ? noReasonsNote : null;
    final taken = settings.showTakenCards
        ? TakenCards(engine.cardsOpponentTook(engine.viewFor(s, _you)))
        : null;
    final centre = _Centre(
      stockKey: _stockKey,
      discardKey: _discardKey,
      stockCount: s.stock.length,
      top: s.discardPile.isEmpty ? null : s.discardPile.last,
      onStock: session.onStock,
      onDiscardPile: session.onDiscardPile,
      stockChance: moveChances?.stock,
      pileChance: moveChances?.pile,
      status: landscape ? null : session.status,
      mayBeLow: taken != null,
      overlay: settings.showNeuralMoves
          ? _OverlayLine(
              looking: _insights.lookingAhead,
              toWin: moveChances?.toWin,
            )
          : null,
    );
    final hand = ArrangedHand(
      arrangement: session.arrangement,
      selected: session.selected,
      moving: session.moving,
      cardWidth: cardWidth,
      oneRow: landscape,
      drawnFrom: _drawnFrom(s),
      discardPile: _rectOf(_discardKey),
      guesses: _insights.guesses,
      moveChances: moveChances == null
          ? null
          : {for (final card in s.hands[_you]) card: ?moveChances.card(card)},
      onTap: session.tap,
      onMove: session.move,
      onDropOnDiscard: (card) => unawaited(session.dropOnDiscard(card)),
    );
    final actions = _ActionBar(
      actions: session.actions,
      hint: session.hint,
      thinking: thinking,
      moveChances: moveChances,
      sort: landscape
          ? _SortButton(
              ways: session.arrangement.ways.length,
              onPressed: session.sort,
            )
          : null,
    );
    if (landscape) {
      const padding = EdgeInsets.fromLTRB(16, 10, 16, 8);
      final width =
          media.size.width - media.padding.horizontal - padding.horizontal;
      // Room above the hand for the chip or the tag of a new card, where there
      // is: three actions come first.
      final spare =
          safeHeight -
          padding.vertical -
          _TopBar.height -
          handRowHeight(context, cardWidth, single: true) -
          _ActionBar.stackHeight(3);
      final wanted = settings.showNeuralMoves
          ? ArrangedHand.chipAbove
          : cardWidth == 72
          ? 12.0
          : 4.0;
      final belowBar = (spare - wanted).clamp(2.0, 6.0);
      final aboveHand = (spare - belowBar).clamp(4.0, wanted);
      return Scaffold(
        body: SafeArea(
          child: Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                topBar,
                SizedBox(height: belowBar),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: TableSideColumn(
                          taken: taken,
                          status: session.status,
                          reason: reason,
                          note: note,
                          deadwood: _Deadwood(session.arrangement),
                        ),
                      ),
                      const SizedBox(width: 16),
                      SizedBox(
                        // On a narrow phone the panel gives way to the sides.
                        width: (width - 2 * 16 - 2 * 240).clamp(200.0, 268.0),
                        child: centre,
                      ),
                      const SizedBox(width: 16),
                      Expanded(child: actions),
                    ],
                  ),
                ),
                SizedBox(height: aboveHand),
                hand,
              ],
            ),
          ),
        ),
      );
    }
    SeatHeader header({double spare = 0}) => SeatHeader(
      name: ai.label,
      score: s.scores[_ai],
      isAi: true,
      thinking: thinking,
      reason: reason,
      note: note,
      cards: s.hands[_ai].length,
      taken: taken,
      spare: spare,
    );
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              topBar,
              const SizedBox(height: 10),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (taken == null)
                        header()
                      else
                        _aboveCentre(context, constraints, centre, header),
                      const SizedBox(height: 8),
                      Expanded(child: centre),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              _HandBar(arrangement: session.arrangement, onSort: session.sort),
              const SizedBox(height: 4),
              hand,
              const SizedBox(height: 8),
              actions,
            ],
          ),
        ),
      ),
    );
  }

  /// The [header] with the taken cards, which may take the height from the
  /// piles in [centre] down to their least.
  static Widget _aboveCentre(
    BuildContext context,
    BoxConstraints constraints,
    _Centre centre,
    SeatHeader Function({double spare}) header,
  ) {
    final least = centre.leastHeight(context, constraints.maxWidth);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(
          constraints.maxHeight - 8 - least,
          SeatHeader.leastHeightWithTaken(context),
        ),
      ),
      child: header(spare: math.max(0, centre.stackedHeight(context) - least)),
    );
  }
}

/// The menu, the score and the hand history; with an [opponent], its line
/// stands before the score.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.you,
    required this.ai,
    this.opponent,
    required this.onMenu,
    required this.onHistory,
  });

  final int you;
  final int ai;
  final Widget? opponent;
  final VoidCallback onMenu;
  final VoidCallback onHistory;

  static const double height = 44;

  @override
  Widget build(BuildContext context) {
    final score = _Score(you: you, ai: ai);
    final opponent = this.opponent;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          _BarButton(
            tooltip: 'Menu',
            icon: Icons.menu_rounded,
            onPressed: onMenu,
          ),
          if (opponent == null)
            Expanded(child: score)
          else
            Expanded(
              // The bar keeps its height, so its text cannot grow without end.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Expanded(child: opponent),
                    const SizedBox(width: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: score,
                    ),
                    const SizedBox(width: 12),
                  ],
                ),
              ),
            ),
          _BarButton(
            tooltip: 'Hand history',
            icon: Icons.schedule_rounded,
            onPressed: onHistory,
          ),
        ],
      ),
    );
  }
}

/// `Game to 100` and both scores, smaller when there is little room.
class _Score extends StatelessWidget {
  const _Score({required this.you, required this.ai});

  final int you;
  final int ai;

  @override
  Widget build(BuildContext context) {
    const score = TextStyle(
      fontFamily: 'Space Grotesk',
      fontSize: 22,
      fontWeight: FontWeight.w700,
    );
    return Semantics(
      label: 'Game to 100, you $you, opponent $ai',
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            const Text(
              'Game to 100',
              style: TextStyle(
                fontFamily: 'Space Grotesk',
                fontSize: 13,
                letterSpacing: 1,
                color: AppColors.muted,
              ),
            ),
            const SizedBox(width: 10),
            Text('$you', style: score.copyWith(color: AppColors.amber)),
            const SizedBox(width: 8),
            const Text(
              '–',
              style: TextStyle(fontSize: 16, color: AppColors.muted),
            ),
            const SizedBox(width: 8),
            Text('$ai', style: score.copyWith(color: AppColors.teal)),
          ],
        ),
      ),
    );
  }
}

/// A square top-bar button; disabled when [onPressed] is null.
class _BarButton extends StatelessWidget {
  const _BarButton({required this.tooltip, required this.icon, this.onPressed});

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    // Not a Container: its border would take 2 pixels off the button.
    return SizedBox.square(
      dimension: 44,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        child: IconButton(
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          icon: Icon(icon, size: 20),
          color: AppColors.text,
          disabledColor: AppColors.muted,
          onPressed: onPressed,
        ),
      ),
    );
  }
}

/// The felt: stock and discard pile, and with a [status] what happens, below
/// the piles or, where it [mayBeLow] and is, beside them.
class _Centre extends StatelessWidget {
  const _Centre({
    required this.stockKey,
    required this.discardKey,
    required this.stockCount,
    required this.top,
    required this.onStock,
    required this.onDiscardPile,
    required this.status,
    this.mayBeLow = false,
    this.overlay,
    this.stockChance,
    this.pileChance,
  });

  final GlobalKey stockKey;
  final GlobalKey discardKey;
  final int stockCount;
  final engine.Card? top;
  final VoidCallback? onStock;
  final VoidCallback? onDiscardPile;

  /// What happens; null when that is said elsewhere, which also leaves the
  /// piles more of the height.
  final String? status;

  /// Whether the status goes beside the piles where the height is short.
  final bool mayBeLow;

  /// Says what the numbers on your moves are, while they are switched on.
  final Widget? overlay;

  /// The chances of drawing (or passing) and of taking the top card.
  final MoveChance? stockChance;
  final MoveChance? pileChance;

  static const double _w = 72;

  static const TextStyle _statusStyle = TextStyle(
    fontSize: 13,
    color: AppColors.text,
  );

  /// The padding and border above and below, with the status beside the piles.
  static const double _lowEdges = 2 * (1 + 1);

  /// The gap between the piles and the status beside them.
  static const double _besideGap = 16;

  /// The least height of the piles.
  static const double _leastPiles = 24;

  /// The height that leaves the piles 44 above a status of two lines. With
  /// less, the status goes beside them. The same for a shorter status, so that
  /// it does not change sides with every move.
  double stackedHeight(BuildContext context) =>
      2 * (12 + 1) +
      44 +
      6 +
      2 * MediaQuery.textScalerOf(context).scale(13) * 1.45 +
      (overlay == null ? 0 : 6 + _OverlayLine.height);

  /// The least height at [width]: the piles small, and beside them the whole
  /// status, its text no larger than normal.
  double leastHeight(BuildContext context, double width) {
    // The piles are about 1.3 times as wide as they are high, and at this
    // height at most as high as three lines.
    final beside = width - 2 * (12 + 1) - _besideGap - 1.3 * 57;
    final text = _statusHeight(
      context,
      beside,
      _normalAtMost(context),
      maxLines: 3,
    );
    return _lowEdges +
        math.max(
          _leastPiles,
          text + (overlay == null ? 0 : _OverlayLine.height),
        );
  }

  static TextScaler _normalAtMost(BuildContext context) =>
      MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1);

  double _statusHeight(
    BuildContext context,
    double width,
    TextScaler scaler, {
    int? maxLines,
  }) {
    var style = DefaultTextStyle.of(context).style.merge(_statusStyle);
    if (MediaQuery.boldTextOf(context)) {
      style = style.copyWith(fontWeight: FontWeight.bold);
    }
    final painter = TextPainter(
      text: TextSpan(text: status, style: style),
      textDirection: Directionality.of(context),
      textScaler: scaler,
      maxLines: maxLines,
    )..layout(maxWidth: math.max(0, width));
    final height = painter.height;
    painter.dispose();
    return height;
  }

  @override
  Widget build(BuildContext context) => mayBeLow && status != null
      ? LayoutBuilder(
          builder: (context, constraints) => _felt(
            context,
            low: constraints.maxHeight < stackedHeight(context),
          ),
        )
      : _felt(context, low: false);

  Widget _felt(BuildContext context, {required bool low}) {
    final status = this.status;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: low
            ? 1
            : status == null
            ? 8
            : 12,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(low ? 16 : 28),
        border: Border.all(color: AppColors.border),
      ),
      child: low
          ? Row(
              children: [
                _piles(),
                const SizedBox(width: _besideGap),
                Expanded(child: _statusBeside(status!)),
              ],
            )
          : Column(
              children: [
                Expanded(child: _piles()),
                if (status != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    status,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: _statusStyle,
                  ),
                ],
                if (overlay case final overlay?) ...[
                  const SizedBox(height: 6),
                  overlay,
                ],
              ],
            ),
    );
  }

  /// [status] and the overlay beside the piles; the text no larger than normal
  /// where the height is too short for its own size.
  Widget _statusBeside(String status) => LayoutBuilder(
    builder: (context, constraints) {
      final height =
          constraints.maxHeight - (overlay == null ? 0 : _OverlayLine.height);
      final scaler = MediaQuery.textScalerOf(context);
      final fits =
          _statusHeight(context, constraints.maxWidth, scaler) <= height;
      final small = _normalAtMost(context);
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: Text(
              status,
              textAlign: TextAlign.center,
              // With an ellipsis, no number would mean one line.
              maxLines: fits
                  ? 99
                  : (height / (small.scale(13) * 1.45)).floor().clamp(1, 5),
              overflow: TextOverflow.ellipsis,
              textScaler: fits ? scaler : small,
              style: _statusStyle,
            ),
          ),
          ?overlay,
        ],
      );
    },
  );

  Widget _piles() {
    const label = TextStyle(fontSize: 12, color: AppColors.muted);
    final top = this.top;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _Pile(
            label: 'Stock, $stockCount cards',
            onTap: onStock,
            chance: stockChance,
            caption: Text('Stock · $stockCount', style: label),
            child: PlayingCard(
              key: stockKey,
              card: null,
              faceUp: false,
              width: _w,
            ),
          ),
          const SizedBox(width: 28),
          _Pile(
            label: top == null
                ? 'Discard pile, empty'
                : 'Discard pile, top $top',
            onTap: onDiscardPile,
            chance: pileChance,
            caption: const Text('Discard', style: label),
            child: KeyedSubtree(
              key: discardKey,
              child: top == null
                  ? Container(
                      width: _w,
                      height: cardHeight(_w) + cardLift,
                      padding: const EdgeInsets.only(top: cardLift),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                      ),
                    )
                  : Transform.rotate(
                      angle: 0.07,
                      child: PlayingCard(card: top, width: _w),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What the numbers on your moves are, and whether better ones are on the
/// way. Always as high, so the piles stay in place; empty when it is not your
/// turn.
class _OverlayLine extends StatelessWidget {
  const _OverlayLine({required this.looking, required this.toWin});

  static const double height = 18;

  /// Whether the thinking bot is still at work.
  final bool looking;

  /// [MoveChances.toWin]; null while there are no numbers.
  final bool? toWin;

  @override
  Widget build(BuildContext context) {
    final text = switch (toWin) {
      null => null,
      _ when looking => 'Quick guess · still thinking…',
      true => 'Your chance to win the game',
      false => 'How often the Level 1 bot plays each move',
    };
    return SizedBox(
      height: height,
      child: text == null
          ? null
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  if (looking) ...[
                    const SizedBox.square(
                      dimension: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.teal,
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    text,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.teal,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _Pile extends StatelessWidget {
  const _Pile({
    required this.label,
    required this.onTap,
    required this.caption,
    required this.child,
    this.chance,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget caption;
  final Widget child;

  /// The chance of the pile's move, at the top centre.
  final MoveChance? chance;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final chance = this.chance;
    return Semantics(
      label: label,
      value: chance?.semantics,
      button: true,
      enabled: enabled,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: enabled
                        ? [
                            BoxShadow(
                              color: AppColors.amber.withValues(alpha: 0.35),
                              blurRadius: 14,
                            ),
                          ]
                        : null,
                  ),
                  child: child,
                ),
                if (chance != null)
                  Positioned(
                    left: -20,
                    right: -20,
                    top: -MoveChanceChip.height / 2,
                    child: Center(
                      child: MoveChanceChip(
                        chance,
                        boxKey: const ValueKey('table-move-chance'),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            caption,
          ],
        ),
      ),
    );
  }
}

/// The deadwood of your groups and the button for the next grouping.
class _HandBar extends StatelessWidget {
  const _HandBar({required this.arrangement, required this.onSort});

  final HandArrangement arrangement;
  final VoidCallback onSort;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(child: _Deadwood(arrangement)),
          const SizedBox(width: 8),
          _SortButton(ways: arrangement.ways.length, onPressed: onSort),
        ],
      ),
    );
  }
}

/// The deadwood of your groups as they lie, and the best when another
/// grouping is lower.
class _Deadwood extends StatelessWidget {
  const _Deadwood(this.arrangement);

  final HandArrangement arrangement;

  @override
  Widget build(BuildContext context) {
    final points = arrangement.deadwoodPoints;
    final best = arrangement.ways.first.deadwoodPoints;
    return Text.rich(
      TextSpan(
        text: 'Deadwood ',
        children: [
          TextSpan(
            text: '$points',
            style: const TextStyle(
              fontFamily: 'Space Grotesk',
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppColors.amber,
            ),
          ),
          if (best < points) TextSpan(text: ' · best $best'),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 14, color: AppColors.muted),
    );
  }
}

/// Goes to the next of the [ways] to group your hand. Its text gets smaller
/// where the width is short.
class _SortButton extends StatelessWidget {
  const _SortButton({required this.ways, required this.onPressed});

  final int ways;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: AppColors.surface,
      ),
      onPressed: onPressed,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          ways > 1 ? 'Sort · $ways ways' : 'Sort',
          maxLines: 1,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// The buttons for what you may do now, or a hint. While the opponent thinks,
/// that is said here: it is where you look for your next move.
///
/// With a [sort] button the bar is a column: that button at the top right, and
/// the others one below the other at the bottom, the primary one last. They get
/// lower to stay clear of [sort]; where the height is too short even for that,
/// the first one stands beside it. The hint may wrap.
class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.actions,
    required this.hint,
    required this.thinking,
    required this.moveChances,
    this.sort,
  });

  /// Each one a button: filled when primary, the pinned one on the right
  /// half; disabled when it cannot be taken.
  final List<TableAction> actions;
  final String? hint;

  /// How long the opponent has been thinking; null when it is not.
  final Duration? thinking;

  /// Puts the move's chance after the label of a knock or a gin.
  final MoveChances? moveChances;
  final Widget? sort;

  static const double _gap = 8;

  /// Between [sort] and the buttons: a tap meant for one must not hit the
  /// other.
  static const double _sortGap = 16;
  static const double _sortHeight = 44;

  /// The least width of a button beside [sort].
  static const double _besideSort = 64;

  /// The least height [n] stacked buttons need.
  static double stackHeight(int n) => n * 44 + (n - 1) * _gap;

  @override
  Widget build(BuildContext context) {
    final sort = this.sort;
    if (sort != null) return _column(sort);
    if (actions.isEmpty) {
      return _thinkingBar() ??
          SizedBox(height: 52, child: Center(child: _hint(maxLines: 1)));
    }
    final pinned = actions.last.pinned ? actions.last : null;
    final rest = pinned == null
        ? actions
        : actions.sublist(0, actions.length - 1);
    final row = Row(
      children: [
        for (var i = 0; i < rest.length; i++) ...[
          if (i > 0) const SizedBox(width: _gap),
          Expanded(child: _button(rest[i])),
        ],
      ],
    );
    return SizedBox(
      height: 52,
      child: pinned == null
          ? row
          : Row(
              children: [
                Expanded(child: row),
                const SizedBox(width: _gap),
                Expanded(child: _button(pinned)),
              ],
            ),
    );
  }

  /// Null while the opponent is not thinking, or not for long: a bot that
  /// answers at once would only make it flash.
  Widget? _thinkingBar() => switch (thinking) {
    final t? when t >= const Duration(milliseconds: 300) => _ThinkingBar(t),
    _ => null,
  };

  Widget _hint({required int maxLines}) => Text(
    hint ?? '',
    textAlign: TextAlign.center,
    maxLines: maxLines,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontSize: 14, color: AppColors.muted),
  );

  Widget _column(Widget sort) {
    final ordered = [
      ...actions.where((a) => !a.primary),
      ...actions.where((a) => a.primary),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final n = ordered.length;
        // A rounding error must not move a button.
        final beside =
            n > 0 &&
            constraints.maxHeight <
                _sortHeight +
                    _sortGap +
                    stackHeight(n) -
                    precisionErrorTolerance;
        final each = n == 0
            ? 0.0
            : (constraints.maxHeight -
                      (beside ? 0 : _sortHeight + _sortGap) -
                      (n - 1) * _gap) /
                  n;
        // Beside [sort] the buttons fill the height, so the first one is in
        // line with it. Where equal heights bring the second one too close to
        // [sort], those below get lower and the first one higher.
        final height = !beside
            ? math.min(52.0, each)
            : n == 1
            ? each
            : math.min(
                each,
                math.max(
                  44.0,
                  (constraints.maxHeight -
                          _sortHeight -
                          _sortGap -
                          (n - 2) * _gap) /
                      (n - 1),
                ),
              );
        final firstHeight = constraints.maxHeight - (n - 1) * (height + _gap);
        final below = beside ? ordered.skip(1) : ordered;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: beside
                      ? SizedBox(
                          height: firstHeight,
                          child: _button(ordered.first),
                        )
                      : const SizedBox(),
                ),
                const SizedBox(width: _sortGap),
                ConstrainedBox(
                  constraints:
                      const BoxConstraints.tightFor(height: _sortHeight)
                          .copyWith(
                            maxWidth: math.max(
                              44,
                              constraints.maxWidth - _sortGap - _besideSort,
                            ),
                          ),
                  child: sort,
                ),
              ],
            ),
            if (n == 0) ...[
              const SizedBox(height: _gap),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: _thinkingBar() ?? _hint(maxLines: 3),
                ),
              ),
            ] else if (!beside)
              const Spacer(),
            for (final (i, a) in below.indexed) ...[
              if (beside || i > 0) const SizedBox(height: _gap),
              SizedBox(height: height, child: _button(a)),
            ],
          ],
        );
      },
    );
  }

  Widget _button(TableAction b) {
    final run = b.run;
    final onPressed = run == null ? null : () => unawaited(run());
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    final move = b.move;
    final chip = move == null ? null : moveChances?.button(move);
    final text = Text(
      b.label,
      maxLines: 1,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
    );
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      child: chip == null
          ? text
          : Semantics(
              value: chip.semantics,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  text,
                  const SizedBox(width: 6),
                  ExcludeSemantics(
                    child: MoveChanceChip(
                      chip,
                      boxKey: const ValueKey('table-move-chance'),
                    ),
                  ),
                ],
              ),
            ),
    );
    const size = Size.fromHeight(52);
    const pad = EdgeInsets.symmetric(horizontal: 6);
    return b.primary
        ? FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: size,
              padding: pad,
              shape: shape,
            ),
            onPressed: onPressed,
            child: label,
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: size,
              padding: pad,
              shape: shape,
              backgroundColor: AppColors.surface,
            ),
            onPressed: onPressed,
            child: label,
          );
  }
}

/// The opponent is thinking, in place of your buttons. The seat's chip says it
/// to a screen reader.
class _ThinkingBar extends StatelessWidget {
  const _ThinkingBar(this.elapsed);

  final Duration elapsed;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.teal.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.teal),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            children: [
              ThinkingDots(elapsed, color: AppColors.teal),
              const SizedBox(width: 10),
              const Text(
                'Your opponent is thinking',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: AppColors.teal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
