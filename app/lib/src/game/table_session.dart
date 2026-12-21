import 'package:flutter/foundation.dart';
import 'package:gin_engine/gin_engine.dart';

import '../ui/action_text.dart';
import 'game_controller.dart';
import 'hand_arrangement.dart';

/// What the knock question shows: the ways to lay down the rest (10 points
/// or less), the melds as your groups lie without the discard, and the cards
/// you have seen (your hand and the discard pile, never the opponent's hand).
typedef KnockQuestion = ({
  List<MeldResult> choices,
  List<List<Card>> onTable,
  Set<Card> seen,
});

/// One action offered to you: its [label], what it does ([run], null when
/// it is shown but cannot be taken), whether it is the [primary] one,
/// whether it is [pinned] to the right half of the bar, and the game [move]
/// it makes, if any.
class TableAction {
  const TableAction(
    this.label,
    this.run, {
    this.primary = false,
    this.pinned = false,
    this.move,
  });

  final String label;
  final Future<void> Function()? run;
  final bool primary;

  /// Takes the right half of the bar, whatever the other actions are, so it
  /// never moves when one more action shows up. Only the last action is
  /// pinned.
  final bool pinned;

  /// The move the button makes: a knock, a gin or a big gin; null for any
  /// other button.
  final Action? move;
}

/// The rules of your turn at the table, without widgets: your arrangement
/// and selection, which follow the game; the actions offered and the status
/// line; when to ask about a knock layout or a passed-up gin, and what each
/// answer does.
///
/// Tells its listeners whenever any of it changes, also when the game
/// moves. [dispose] stops following the controller.
class TableSession extends ChangeNotifier {
  TableSession({
    required this.controller,
    required String Function(String name) label,
    required this._askKnock,
    required this._askPassGin,
  }) {
    opponent = label(controller.seats[opponentSeat].name);
    _reset();
    controller.addListener(_changed);
  }

  final GameController controller;

  /// The opponent's name in the status line.
  late final String opponent;

  /// Asks which melds to lay down; null leaves the knock.
  final Future<MeldResult?> Function(KnockQuestion q) _askKnock;

  /// Asks before a discard that passes up a gin: true for gin, false to
  /// discard anyway, null to do neither.
  final Future<bool?> Function() _askPassGin;

  late HandArrangement _arrangement;
  late int _handNo;
  Card? _selected;
  bool _moving = false;

  /// Whether a question is open, so a second tap asks no other.
  bool _asking = false;
  bool _disposed = false;

  GameController get _c => controller;

  /// Your seat; seat 0 when no seat is human.
  int get you => _c.humanSeat ?? 0;

  /// The opponent's seat.
  int get opponentSeat => 1 - you;

  /// Your hand in your own order.
  HandArrangement get arrangement => _arrangement;

  /// The card tapped last, if any.
  Card? get selected => _selected;

  /// Whether [selected] waits for the card it should follow.
  bool get moving => _moving;

  /// A new hand: sorted, nothing selected.
  void _reset() {
    final s = _c.state;
    _arrangement = HandArrangement.sorted(s.hands[you]);
    _handNo = s.handNo;
    _selected = null;
    _moving = false;
  }

  void _changed() {
    _follow();
    notifyListeners();
  }

  /// Follows the state: a new hand starts sorted; a drawn card ends the
  /// selection, and so does the selected card leaving the hand.
  void _follow() {
    final s = _c.state;
    if (s.handNo != _handNo) return _reset();
    final before = _arrangement.cards.length;
    _arrangement = _arrangement.withHand(s.hands[you]);
    final sel = _selected;
    if (_arrangement.cards.length > before ||
        (sel != null && !_arrangement.cards.contains(sel))) {
      _selected = null;
      _moving = false;
    }
  }

  void _update(void Function() change) {
    change();
    notifyListeners();
  }

  void _act(Action a) {
    _c.act(a);
    _update(() {
      _selected = null;
      _moving = false;
      _follow();
    });
  }

  /// A tap on [card]: ends a move after it, otherwise selects it or, when
  /// it is selected, lets go.
  void tap(Card card) => _update(() {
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

  /// [card] dragged next to [beside]; ignored unless both are in the hand.
  void move(Card card, {required Card beside, required bool after}) {
    final cards = _arrangement.cards;
    if (!cards.contains(card) || !cards.contains(beside)) return;
    _update(() {
      _arrangement = _arrangement.move(card, beside: beside, after: after);
      _moving = false;
    });
  }

  /// The next way to group the hand.
  void sort() => _update(() {
    _arrangement = _arrangement.sortNext();
    _moving = false;
  });

  void _newGroup() => _update(() {
    final sel = _selected;
    if (sel != null && _arrangement.cards.contains(sel)) {
      _arrangement = _arrangement.moveToNewGroup(sel);
    }
    _selected = null;
    _moving = false;
  });

  /// [card] dropped on the discard pile: discards it when that is legal,
  /// asking first when it could go gin.
  Future<void> dropOnDiscard(Card card) async {
    final discard = Discard(card);
    final legal = _c.humanLegal;
    if (!legal.contains(discard)) return;
    final gin = Gin(card);
    await _discard(discard, gin: legal.contains(gin) ? gin : null);
  }

  /// Discards, but when [gin] is possible with the same card asks first
  /// whether to go gin instead; no answer changes nothing.
  Future<void> _discard(Discard discard, {Gin? gin}) async {
    if (gin == null) return _act(discard);
    if (_asking) return;
    final s = _c.state;
    _asking = true;
    final bool? goGin;
    try {
      goGin = await _askPassGin();
    } finally {
      _asking = false;
    }
    if (goGin == null || _disposed || !identical(_c.state, s)) return;
    _act(goGin ? gin : discard);
  }

  /// Knocks with [knock]'s discard. With more than one way to group the
  /// other cards (10 points or less), asks which melds to lay down first;
  /// no answer changes nothing.
  Future<void> _knock(Knock knock) async {
    if (_asking) return;
    final s = _c.state;
    final rest = [
      for (final c in s.hands[you])
        if (c != knock.discard) c,
    ];
    final ways = [
      for (final w in meldChoices(rest))
        if (w.deadwoodPoints <= 10) w,
    ];
    if (ways.length <= 1) return _act(knock);
    _asking = true;
    final MeldResult? chosen;
    try {
      chosen = await _askKnock((
        choices: ways,
        onTable: [
          for (final g in _arrangement.groups)
            if (g.where((c) => c != knock.discard).toList() case final m
                when isMeld(m))
              m,
        ],
        seen: {...s.hands[you], ...s.discardPile},
      ));
    } finally {
      _asking = false;
    }
    if (chosen == null || _disposed || !identical(_c.state, s)) return;
    _act(Knock(knock.discard, melds: chosen.melds));
  }

  /// A tap on the stock: draws when that is legal.
  void Function()? get onStock => _c.humanLegal.contains(const DrawStock())
      ? () => _act(const DrawStock())
      : null;

  /// A tap on the discard pile: takes its top card when that is legal.
  void Function()? get onDiscardPile {
    final take = _c.humanLegal.whereType<TakeDiscard>().firstOrNull;
    return take == null ? null : () => _act(take);
  }

  /// The actions for the selection, the move in progress or your turn.
  List<TableAction> get actions {
    final s = _c.state;
    final legal = _c.humanLegal;
    final sel = _selected;
    Future<void> Function() sync(void Function() f) =>
        () async => f();
    if (sel != null && _moving) {
      return [
        TableAction('Cancel', sync(() => _update(() => _moving = false))),
        TableAction('Start a new group', sync(_newGroup)),
      ];
    }
    if (sel != null) {
      final actions = [
        TableAction('Move', sync(() => _update(() => _moving = true))),
      ];
      final discarding = s.turn == you && s.phase == Phase.discard;
      if (!discarding || legal.isEmpty) return actions;
      Action? end;
      for (final a in legal) {
        if (a case Gin(:final discard) when discard == sel) end = a;
      }
      if (end == null) {
        for (final a in legal) {
          if (a case Knock(:final discard) when discard == sel) end = a;
        }
      }
      final discard = Discard(sel);
      if (end is Gin) {
        // Gin is the move to make: it takes the primary pinned slot.
        final gin = end;
        return actions
          ..add(TableAction('Discard $sel', () => _discard(discard, gin: gin)))
          ..add(
            TableAction(
              'Gin',
              sync(() => _act(gin)),
              primary: true,
              pinned: true,
              move: gin,
            ),
          );
      }
      if (end case final Knock knock) {
        actions.add(TableAction('Knock', () => _knock(knock), move: knock));
      }
      if (sel == s.takenThisTurn || !legal.contains(discard)) {
        actions.add(const TableAction('Keep it this turn', null, pinned: true));
      } else {
        actions.add(
          TableAction(
            'Discard $sel',
            () => _discard(discard),
            primary: true,
            pinned: true,
          ),
        );
      }
      return actions;
    }
    final primary = <TableAction>[];
    final secondary = <TableAction>[];
    for (final a in legal) {
      final run = sync(() => _act(a));
      switch (a) {
        case TakeUpcard(:final card) || TakeDiscard(:final card):
          primary.add(TableAction('Take $card', run, primary: true));
        case PassUpcard():
          secondary.add(TableAction('Pass', run));
        case DrawStock():
          secondary.add(TableAction('Draw from stock', run));
        case BigGin():
          primary.add(TableAction('Big gin', run, primary: true, move: a));
        default:
          break;
      }
    }
    return [...primary, ...secondary];
  }

  /// Shown in place of the actions when there are none.
  String? get hint => _c.humanLegal.any((a) => a is Discard)
      ? 'Tap a card to discard or move it'
      : null;

  /// What happens: the move in progress, or the opponent's last move and
  /// whose turn it is.
  String get status {
    final sel = _selected;
    if (_moving && sel != null) return 'Tap the card that $sel should follow.';
    final s = _c.state;
    if (s.phase == Phase.handOver || s.phase == Phase.gameOver) {
      return 'Hand over.';
    }
    var last = '';
    if (s.history.isNotEmpty && s.history.last.seat == opponentSeat) {
      last = switch (s.history.last.action) {
        Discard(:final card) => '$opponent ${_drew()}discarded $card. ',
        PassUpcard() => '$opponent passed. ',
        _ => '',
      };
    }
    if (s.turn != you) return '$last$opponent to play.';
    final prompt = switch (s.phase) {
      Phase.upcard => 'Your turn: take the upcard or pass.',
      Phase.draw => 'Your turn: draw a card.',
      _ => 'Your turn: discard a card.',
    };
    return '$last$prompt';
  }

  /// Where the opponent's last turn got its card, up to `and `. Only a card
  /// from the discard is named: the stock's is secret.
  String _drew() => switch (drawBeforeLastMove(_c.steps, opponentSeat)) {
    TakeDiscard(:final card) ||
    TakeUpcard(:final card) => 'took $card from the discard and ',
    DrawStock() => 'drew from the stock and ',
    _ => '',
  };

  @override
  void dispose() {
    _disposed = true;
    controller.removeListener(_changed);
    super.dispose();
  }
}
