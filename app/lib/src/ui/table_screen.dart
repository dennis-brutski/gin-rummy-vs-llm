import 'dart:async';

import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:gin_llm/gin_llm.dart' show AnswerMode;
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../game/hand_arrangement.dart';
import '../game/table_session.dart';
import '../models/background_teacher.dart';
import '../models/hand_guess_net.dart';
import '../models/model_catalog.dart';
import '../models/teacher_values.dart';
import 'arranged_hand.dart';
import 'gin_warning.dart';
import 'hand_history_sheet.dart';
import 'knock_sheet.dart';
import 'playing_card.dart';
import 'rules_screen.dart';
import 'seat_header.dart';
import 'table_menu.dart';
import 'teacher_chip.dart';
import 'theme.dart';

/// The table for a game against a bot or an LLM: scores, the opponent's
/// seat, stock and discard pile, your hand and the actions you may take.
///
/// Your hand is in your own order ([HandArrangement]): you can move cards
/// at any time, also while the opponent decides. Only
/// [GameController.humanLegal] actions are offered. The end of a hand is the
/// caller's to handle.
class TableScreen extends StatefulWidget {
  const TableScreen({
    super.key,
    required this.controller,
    required this.catalog,
    this.showReasoningLive = false,
    this.showGuess = false,
    this.guessWeights = loadGuessWeights,
    this.showTeacher = false,
    this.teacherDeals = 160,
    this.teacher = overlayTeacher,
    this.mode = AnswerMode.jsonReason,
    this.onNewGame,
  });

  final GameController controller;

  /// Names the opponent.
  final ModelCatalog catalog;

  /// Shows the opponent's last reason during the hand.
  final bool showReasoningLive;

  /// Debug: shows on each card of your hand how likely the opponent's
  /// guessing network thinks you hold it, from what the opponent has seen.
  final bool showGuess;

  /// Loads the guessing network for [showGuess]: from the app's assets.
  final Future<engine.NetWeights> Function() guessWeights;

  /// Debug: shows on each of your moves the points the Teacher expects for
  /// it, worked out from your view, and marks the move it would play.
  final bool showTeacher;

  /// The deals the Teacher of [showTeacher] imagines.
  final int teacherDeals;

  /// Makes the Teacher of [showTeacher] for [teacherDeals] deals.
  final engine.Player Function(int deals) teacher;

  /// The app's answer mode: with [showReasoningLive], a model that plays
  /// without reasons under it is said to.
  final AnswerMode mode;

  /// Called after the menu's `New game` is confirmed and the table is left.
  final VoidCallback? onNewGame;

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  late TableSession _session;

  /// The guessing network, once loaded for [TableScreen.showGuess].
  engine.NetWeights? _guessNet;

  /// The state [_guesses] were worked out for.
  engine.GameState? _guessedFor;
  Map<engine.Card, double>? _guesses;

  /// The Teacher of [TableScreen.showTeacher], made when first asked.
  engine.Player? _teacher;

  /// The state the Teacher was last asked about, the question itself (a
  /// fresh object each time, so a late answer is known) and what it said.
  engine.GameState? _taughtFor;
  Object? _question;
  TeacherValues? _taught;

  final _stockKey = GlobalKey();
  final _discardKey = GlobalKey();

  GameController get _c => widget.controller;

  int get _you => _session.you;

  int get _ai => _session.opponentSeat;

  @override
  void initState() {
    super.initState();
    _open();
    _loadGuessNet();
  }

  @override
  void didUpdateWidget(TableScreen old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      _session.dispose();
      _open();
    }
    if (widget.showGuess && !old.showGuess) _loadGuessNet();
    if (widget.teacherDeals != old.teacherDeals) {
      _teacher = null;
      _forgetTeacher();
    }
    if (!widget.showTeacher) _forgetTeacher();
    _teach();
  }

  void _forgetTeacher() {
    _taughtFor = null;
    _question = null;
    _taught = null;
  }

  /// Asks the Teacher about your move, once per state, while
  /// [TableScreen.showTeacher] is on and you have a choice. Never waits for
  /// an earlier question; an answer for a state that is gone is dropped.
  void _teach() {
    final s = _c.state;
    final legal = _c.humanLegal;
    if (!widget.showTeacher || legal.length < 2 || s.turn != _you) return;
    if (identical(s, _taughtFor)) return;
    final question = Object();
    _taughtFor = s;
    _question = question;
    _taught = TeacherValues(legal);
    final teacher = _teacher ??= widget.teacher(widget.teacherDeals);
    teacher.decide(engine.viewFor(s, _you), legal).then((d) {
      if (!mounted || !identical(_question, question)) return;
      setState(() => _taught = TeacherValues(legal, d));
    }, onError: (Object e) => debugPrint('Teacher failed: $e'));
  }

  /// The Teacher's values of your moves in [s]; null when off or when you
  /// have no choice to make.
  TeacherValues? _teacherValuesFor(engine.GameState s) =>
      widget.showTeacher && identical(s, _taughtFor) && _c.humanLegal.length > 1
      ? _taught
      : null;

  /// Loads the guessing network once, only while [TableScreen.showGuess] is
  /// on. Without it the hand shows no guess.
  void _loadGuessNet() {
    if (!widget.showGuess || _guessNet != null) return;
    widget.guessWeights().then((net) {
      if (mounted) setState(() => _guessNet = net);
    }, onError: (Object e) => debugPrint('Guess weights not loaded: $e'));
  }

  /// For each card of your hand in [s], how likely the opponent thinks you
  /// hold it; worked out once per move. Null when off, before the network is
  /// loaded or once the hand is over.
  Map<engine.Card, double>? _guessesFor(engine.GameState s) {
    final net = _guessNet;
    if (!widget.showGuess ||
        net == null ||
        s.phase == engine.Phase.handOver ||
        s.phase == engine.Phase.gameOver) {
      return null;
    }
    if (!identical(s, _guessedFor)) {
      // 11 cards while you discard: the chances add up to your hand's size.
      final chances = engine.guessChances(
        engine.viewFor(s, _ai),
        net,
        handSize: s.hands[_you].length,
      );
      _guessedFor = s;
      _guesses = {
        // The chances are by card bit: suit × 13 + rank − 1.
        for (final card in s.hands[_you])
          card: chances[card.suit.index * 13 + card.rank - 1],
      };
    }
    return _guesses;
  }

  @override
  void dispose() {
    _session.dispose();
    super.dispose();
  }

  /// A session for the controller, rebuilt whenever it changes, and the
  /// controller started.
  void _open() {
    final c = widget.controller;
    _session = TableSession(
      controller: c,
      label: widget.catalog.label,
      askKnock: (q) => showKnockSheet(
        context,
        choices: q.choices,
        onTable: q.onTable,
        seen: q.seen,
      ),
      askPassGin: () => confirmPassGin(context),
    )..addListener(_changed);
    _forgetTeacher();
    _teach();
    unawaited(c.start());
  }

  void _changed() {
    if (!mounted) return;
    _teach();
    setState(() {});
  }

  /// Opens the menu and does what is picked there: leave the table (the
  /// game stays saved), show the rules, or, once confirmed, leave for a new
  /// game.
  Future<void> _menu() async {
    final s = _c.state;
    final choice = await showTableMenu(
      context,
      handNo: s.handNo,
      opponent: widget.catalog.label(_c.seats[_ai].name),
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
    final s = _c.state;
    final ai = _c.seats[_ai];
    final reason = widget.showReasoningLive
        ? _c.lastDecision[_ai]?.reason
        : null;
    final noReasons =
        widget.showReasoningLive &&
        (widget.catalog.byId(ai.name)?.playsWithoutReasons(widget.mode) ??
            false);
    final media = MediaQuery.of(context);
    final safeHeight =
        media.size.height - media.padding.top - media.padding.bottom;
    final cardWidth = safeHeight >= 700 ? 72.0 : 56.0;
    final teacher = _teacherValuesFor(s);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _TopBar(
                you: s.scores[_you],
                ai: s.scores[_ai],
                onMenu: _menu,
                onHistory: () => showHandHistory(
                  context,
                  controller: _c,
                  you: _you,
                  opponent: widget.catalog.label(ai.name),
                  showReasons: widget.showReasoningLive,
                  noReasons: noReasons,
                ),
              ),
              const SizedBox(height: 10),
              SeatHeader(
                name: widget.catalog.label(ai.name),
                score: s.scores[_ai],
                isAi: true,
                thinking: _c.thinkingSeat == _ai ? _c.thinkingFor : null,
                reason: reason,
                note: noReasons ? noReasonsNote : null,
                cards: s.hands[_ai].length,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: _Centre(
                  stockKey: _stockKey,
                  discardKey: _discardKey,
                  stockCount: s.stock.length,
                  top: s.discardPile.isEmpty ? null : s.discardPile.last,
                  onStock: session.onStock,
                  onDiscardPile: session.onDiscardPile,
                  stockTeacher: teacher?.stock,
                  pileTeacher: teacher?.pile,
                  status: session.status,
                ),
              ),
              const SizedBox(height: 6),
              _HandBar(arrangement: session.arrangement, onSort: session.sort),
              const SizedBox(height: 4),
              ArrangedHand(
                arrangement: session.arrangement,
                selected: session.selected,
                moving: session.moving,
                cardWidth: cardWidth,
                drawnFrom: _drawnFrom(s),
                discardPile: _rectOf(_discardKey),
                guesses: _guessesFor(s),
                teacher: teacher == null
                    ? null
                    : {
                        for (final card in s.hands[_you])
                          card: ?teacher.card(card),
                      },
                onTap: session.tap,
                onMove: session.move,
                onDropOnDiscard: (card) =>
                    unawaited(session.dropOnDiscard(card)),
              ),
              const SizedBox(height: 8),
              _ActionBar(
                actions: session.actions,
                hint: session.hint,
                teacher: teacher,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.you,
    required this.ai,
    required this.onMenu,
    required this.onHistory,
  });

  final int you;
  final int ai;
  final VoidCallback onMenu;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context) {
    const score = TextStyle(
      fontFamily: 'Space Grotesk',
      fontSize: 22,
      fontWeight: FontWeight.w700,
    );
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          _BarButton(
            tooltip: 'Menu',
            icon: Icons.menu_rounded,
            onPressed: onMenu,
          ),
          Expanded(
            child: Semantics(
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

/// A square top-bar button; disabled when [onPressed] is null.
class _BarButton extends StatelessWidget {
  const _BarButton({required this.tooltip, required this.icon, this.onPressed});

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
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
    );
  }
}

/// The felt: stock and discard pile, and a line saying what happens.
class _Centre extends StatelessWidget {
  const _Centre({
    required this.stockKey,
    required this.discardKey,
    required this.stockCount,
    required this.top,
    required this.onStock,
    required this.onDiscardPile,
    required this.status,
    this.stockTeacher,
    this.pileTeacher,
  });

  final GlobalKey stockKey;
  final GlobalKey discardKey;
  final int stockCount;
  final engine.Card? top;
  final VoidCallback? onStock;
  final VoidCallback? onDiscardPile;
  final String status;

  /// The Teacher's values of drawing (or passing) and of taking the top card.
  final TeacherChip? stockTeacher;
  final TeacherChip? pileTeacher;

  static const double _w = 72;

  @override
  Widget build(BuildContext context) {
    const label = TextStyle(fontSize: 12, color: AppColors.muted);
    final top = this.top;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _Pile(
                    label: 'Stock, $stockCount cards',
                    onTap: onStock,
                    teacher: stockTeacher,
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
                    teacher: pileTeacher,
                    caption: const Text('Discard', style: label),
                    child: KeyedSubtree(
                      key: discardKey,
                      child: top == null
                          ? Container(
                              width: _w,
                              height: _w * 74 / 52 + 10,
                              padding: const EdgeInsets.only(top: 10),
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
            ),
          ),
          const SizedBox(height: 6),
          Text(
            status,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: AppColors.text),
          ),
        ],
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
    this.teacher,
  });

  final String label;
  final VoidCallback? onTap;
  final Widget caption;
  final Widget child;

  /// The Teacher's value of the pile's move, at the top centre.
  final TeacherChip? teacher;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final teacher = this.teacher;
    return Semantics(
      label: label,
      value: teacher?.semantics,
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
                if (teacher != null)
                  Positioned(
                    left: -20,
                    right: -20,
                    top: -TeacherChipView.height / 2,
                    child: Center(
                      child: TeacherChipView(
                        teacher,
                        boxKey: const ValueKey('table-teacher'),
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

/// The deadwood of your groups as they lie, the best when another grouping
/// is lower, and the button for the next grouping.
class _HandBar extends StatelessWidget {
  const _HandBar({required this.arrangement, required this.onSort});

  final HandArrangement arrangement;
  final VoidCallback onSort;

  @override
  Widget build(BuildContext context) {
    final points = arrangement.deadwoodPoints;
    final ways = arrangement.ways;
    final best = ways.first.deadwoodPoints;
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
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
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(44, 44),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              backgroundColor: AppColors.surface,
            ),
            onPressed: onSort,
            child: Text(
              ways.length > 1 ? 'Sort · ${ways.length} ways' : 'Sort',
              maxLines: 1,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

/// The buttons for what you may do now, or a hint.
class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.actions,
    required this.hint,
    required this.teacher,
  });

  /// Each one a button: filled when primary, the pinned one on the right
  /// half; disabled when it cannot be taken.
  final List<TableAction> actions;
  final String? hint;

  /// Puts the Teacher's value after the label of a knock or a gin.
  final TeacherValues? teacher;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) {
      return SizedBox(
        height: 52,
        child: Center(
          child: Text(
            hint ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, color: AppColors.muted),
          ),
        ),
      );
    }
    final pinned = actions.last.pinned ? actions.last : null;
    final rest = pinned == null
        ? actions
        : actions.sublist(0, actions.length - 1);
    final row = Row(
      children: [
        for (var i = 0; i < rest.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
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
                const SizedBox(width: 8),
                Expanded(child: _button(pinned)),
              ],
            ),
    );
  }

  Widget _button(TableAction b) {
    final run = b.run;
    final onPressed = run == null ? null : () => unawaited(run());
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    final move = b.move;
    final chip = move == null ? null : teacher?.button(move);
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
                    child: TeacherChipView(
                      chip,
                      boxKey: const ValueKey('table-teacher'),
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
