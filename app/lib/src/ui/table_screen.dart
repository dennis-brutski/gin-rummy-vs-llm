import 'dart:async';

import 'package:gin_engine/gin_engine.dart' as engine;
import 'package:gin_llm/gin_llm.dart' show AnswerMode;
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../game/hand_arrangement.dart';
import '../game/human_player.dart';
import '../models/model_catalog.dart';
import 'action_text.dart';
import 'arranged_hand.dart';
import 'gin_warning.dart';
import 'hand_history_sheet.dart';
import 'knock_sheet.dart';
import 'playing_card.dart';
import 'rules_screen.dart';
import 'seat_header.dart';
import 'table_menu.dart';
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
    this.mode = AnswerMode.jsonReason,
    this.onNewGame,
  });

  final GameController controller;

  /// Names the opponent.
  final ModelCatalog catalog;

  /// Shows the opponent's last reason during the hand.
  final bool showReasoningLive;

  /// The app's answer mode: with [showReasoningLive], a model that plays
  /// without reasons under it is said to.
  final AnswerMode mode;

  /// Called after the menu's `New game` is confirmed and the table is left.
  final VoidCallback? onNewGame;

  @override
  State<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<TableScreen> {
  late HandArrangement _arrangement;
  late int _handNo;
  engine.Card? _selected;

  /// Whether [_selected] waits for the card it should follow.
  bool _moving = false;

  final _stockKey = GlobalKey();
  final _discardKey = GlobalKey();

  GameController get _c => widget.controller;

  int get _you {
    final i = _c.seats.indexWhere((s) => s.player is HumanPlayer);
    return i < 0 ? 0 : i;
  }

  int get _ai => 1 - _you;

  @override
  void initState() {
    super.initState();
    _reset();
    _c.addListener(_changed);
    unawaited(_c.start());
  }

  @override
  void didUpdateWidget(TableScreen old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _reset();
      unawaited(widget.controller.start());
    }
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    super.dispose();
  }

  /// A new hand or a new controller: sorted, nothing selected.
  void _reset() {
    final s = _c.state;
    _arrangement = HandArrangement.sorted(s.hands[_you]);
    _handNo = s.handNo;
    _selected = null;
    _moving = false;
  }

  void _changed() {
    if (!mounted) return;
    setState(_follow);
  }

  /// Follows the state: a new hand starts sorted; a drawn card ends the
  /// selection, and so does the selected card leaving the hand.
  void _follow() {
    final s = _c.state;
    if (s.handNo != _handNo) return _reset();
    final before = _arrangement.cards.length;
    _arrangement = _arrangement.withHand(s.hands[_you]);
    final sel = _selected;
    if (_arrangement.cards.length > before ||
        (sel != null && !_arrangement.cards.contains(sel))) {
      _selected = null;
      _moving = false;
    }
  }

  void _act(engine.Action a) {
    _c.act(a);
    setState(() {
      _selected = null;
      _moving = false;
      _follow();
    });
  }

  /// Whether the knock sheet or the gin warning is open, so a second tap
  /// opens no other.
  bool _asking = false;

  /// Knocks with [knock]'s discard. With more than one way to group the
  /// other cards (10 points or less), asks which melds to lay down first;
  /// closing the sheet without a choice changes nothing. Reads only your
  /// hand and the discard pile, never the opponent's hand.
  Future<void> _knock(engine.Knock knock) async {
    if (_asking) return;
    final s = _c.state;
    final rest = [
      for (final c in s.hands[_you])
        if (c != knock.discard) c,
    ];
    final ways = [
      for (final w in engine.meldChoices(rest))
        if (w.deadwoodPoints <= 10) w,
    ];
    if (ways.length <= 1) return _act(knock);
    _asking = true;
    final engine.MeldResult? chosen;
    try {
      chosen = await showKnockSheet(
        context,
        choices: ways,
        onTable: [
          for (final g in _arrangement.groups)
            if (g.where((c) => c != knock.discard).toList() case final m
                when engine.isMeld(m))
              m,
        ],
        seen: {...s.hands[_you], ...s.discardPile},
      );
    } finally {
      _asking = false;
    }
    if (chosen == null || !mounted || !identical(_c.state, s)) return;
    _act(engine.Knock(knock.discard, melds: chosen.melds));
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

  void _tap(engine.Card card) {
    setState(() {
      final sel = _selected;
      if (_moving && sel != null) {
        if (card != sel) {
          _arrangement = _arrangement.move(sel, beside: card, after: true);
          _selected = null;
        }
        _moving = false;
        return;
      }
      _selected = sel == card ? null : card;
    });
  }

  void _move(
    engine.Card card, {
    required engine.Card beside,
    required bool after,
  }) {
    final cards = _arrangement.cards;
    if (!cards.contains(card) || !cards.contains(beside)) return;
    setState(() {
      _arrangement = _arrangement.move(card, beside: beside, after: after);
      _moving = false;
    });
  }

  void _dropOnDiscard(engine.Card card) {
    final discard = engine.Discard(card);
    final legal = _c.humanLegal;
    if (!legal.contains(discard)) return;
    final gin = engine.Gin(card);
    _discard(discard, gin: legal.contains(gin) ? gin : null);
  }

  /// Discards, but when [gin] is possible with the same card asks first
  /// whether to go gin instead; closing the question changes nothing.
  Future<void> _discard(engine.Discard discard, {engine.Gin? gin}) async {
    if (gin == null) return _act(discard);
    if (_asking) return;
    final s = _c.state;
    _asking = true;
    final bool? goGin;
    try {
      goGin = await confirmPassGin(context);
    } finally {
      _asking = false;
    }
    if (goGin == null || !mounted || !identical(_c.state, s)) return;
    _act(goGin ? gin : discard);
  }

  void _sort() => setState(() {
    _arrangement = _arrangement.sortNext();
    _moving = false;
  });

  void _newGroup() => setState(() {
    final sel = _selected;
    if (sel != null && _arrangement.cards.contains(sel)) {
      _arrangement = _arrangement.moveToNewGroup(sel);
    }
    _selected = null;
    _moving = false;
  });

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
    final s = _c.state;
    final legal = _c.humanLegal;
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
    final sel = _selected;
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
                  onStock: legal.contains(const engine.DrawStock())
                      ? () => _act(const engine.DrawStock())
                      : null,
                  onDiscardPile: legal.whereType<engine.TakeDiscard>().isEmpty
                      ? null
                      : () => _act(legal.whereType<engine.TakeDiscard>().first),
                  status: _moving && sel != null
                      ? 'Tap the card that $sel should follow.'
                      : _status(s, legal),
                ),
              ),
              const SizedBox(height: 6),
              _HandBar(arrangement: _arrangement, onSort: _sort),
              const SizedBox(height: 4),
              ArrangedHand(
                arrangement: _arrangement,
                selected: sel,
                moving: _moving,
                cardWidth: cardWidth,
                drawnFrom: _drawnFrom(s),
                discardPile: _rectOf(_discardKey),
                onTap: _tap,
                onMove: _move,
                onDropOnDiscard: _dropOnDiscard,
              ),
              const SizedBox(height: 8),
              _ActionBar(buttons: _buttons(s, legal), hint: _hint(s, legal)),
            ],
          ),
        ),
      ),
    );
  }

  /// The buttons for the selection, the move in progress or your turn.
  List<_Button> _buttons(engine.GameState s, List<engine.Action> legal) {
    final sel = _selected;
    if (sel != null && _moving) {
      return [
        _Button('Cancel', () => setState(() => _moving = false)),
        _Button('Start a new group', _newGroup),
      ];
    }
    if (sel != null) {
      final buttons = [_Button('Move', () => setState(() => _moving = true))];
      final discarding = s.turn == _you && s.phase == engine.Phase.discard;
      if (!discarding || legal.isEmpty) return buttons;
      engine.Action? end;
      for (final a in legal) {
        if (a case engine.Gin(:final discard) when discard == sel) end = a;
      }
      if (end == null) {
        for (final a in legal) {
          if (a case engine.Knock(:final discard) when discard == sel) end = a;
        }
      }
      final discard = engine.Discard(sel);
      if (end is engine.Gin) {
        // Gin is the move to make: it takes the primary pinned slot.
        final gin = end;
        return buttons
          ..add(_Button('Discard $sel', () => _discard(discard, gin: gin)))
          ..add(_Button('Gin', () => _act(gin), primary: true, pinned: true));
      }
      if (end case final engine.Knock knock) {
        buttons.add(_Button('Knock', () => _knock(knock)));
      }
      if (sel == s.takenThisTurn || !legal.contains(discard)) {
        buttons.add(const _Button('Keep it this turn', null, pinned: true));
      } else {
        buttons.add(
          _Button(
            'Discard $sel',
            () => _discard(discard),
            primary: true,
            pinned: true,
          ),
        );
      }
      return buttons;
    }
    final primary = <_Button>[];
    final secondary = <_Button>[];
    for (final a in legal) {
      switch (a) {
        case engine.TakeUpcard(:final card) || engine.TakeDiscard(:final card):
          primary.add(_Button('Take $card', () => _act(a), primary: true));
        case engine.PassUpcard():
          secondary.add(_Button('Pass', () => _act(a)));
        case engine.DrawStock():
          secondary.add(_Button('Draw from stock', () => _act(a)));
        case engine.BigGin():
          primary.add(_Button('Big gin', () => _act(a), primary: true));
        default:
          break;
      }
    }
    return [...primary, ...secondary];
  }

  String? _hint(engine.GameState s, List<engine.Action> legal) =>
      legal.any((a) => a is engine.Discard)
      ? 'Tap a card to discard or move it'
      : null;

  String _status(engine.GameState s, List<engine.Action> legal) {
    final ai = widget.catalog.label(_c.seats[_ai].name);
    if (s.phase == engine.Phase.handOver || s.phase == engine.Phase.gameOver) {
      return 'Hand over.';
    }
    var last = '';
    if (s.history.isNotEmpty && s.history.last.seat == _ai) {
      last = switch (s.history.last.action) {
        engine.Discard(:final card) => '$ai ${_drew()}discarded $card. ',
        engine.PassUpcard() => '$ai passed. ',
        _ => '',
      };
    }
    if (s.turn != _you) return '$last$ai to play.';
    final prompt = switch (s.phase) {
      engine.Phase.upcard => 'Your turn: take the upcard or pass.',
      engine.Phase.draw => 'Your turn: draw a card.',
      _ => 'Your turn: discard a card.',
    };
    return '$last$prompt';
  }

  /// Where the opponent's last turn got its card, up to `and `. Only a card
  /// from the discard is named: the stock's is secret.
  String _drew() => switch (drawBeforeLastMove(_c.steps, _ai)) {
    engine.TakeDiscard(:final card) ||
    engine.TakeUpcard(:final card) => 'took $card from the discard and ',
    engine.DrawStock() => 'drew from the stock and ',
    _ => '',
  };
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
  });

  final GlobalKey stockKey;
  final GlobalKey discardKey;
  final int stockCount;
  final engine.Card? top;
  final VoidCallback? onStock;
  final VoidCallback? onDiscardPile;
  final String status;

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
  });

  final String label;
  final VoidCallback? onTap;
  final Widget caption;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      label: label,
      button: true,
      enabled: enabled,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisSize: MainAxisSize.min,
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

/// A button of the action bar; disabled when [onPressed] is null.
class _Button {
  const _Button(
    this.text,
    this.onPressed, {
    this.primary = false,
    this.pinned = false,
  });

  final String text;
  final VoidCallback? onPressed;
  final bool primary;

  /// Takes the right half of the bar, whatever the other buttons are, so it
  /// never moves when one more button shows up.
  final bool pinned;
}

/// The buttons for what you may do now, or a hint.
class _ActionBar extends StatelessWidget {
  const _ActionBar({required this.buttons, required this.hint});

  final List<_Button> buttons;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    if (buttons.isEmpty) {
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
    final pinned = buttons.last.pinned ? buttons.last : null;
    final rest = pinned == null
        ? buttons
        : buttons.sublist(0, buttons.length - 1);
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

  Widget _button(_Button b) {
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        b.text,
        maxLines: 1,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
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
            onPressed: b.onPressed,
            child: label,
          )
        : OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: size,
              padding: pad,
              shape: shape,
              backgroundColor: AppColors.surface,
            ),
            onPressed: b.onPressed,
            child: label,
          );
  }
}
