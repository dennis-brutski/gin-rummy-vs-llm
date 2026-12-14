import 'package:gin_engine/gin_engine.dart';

/// Your own order of your hand: a list of groups, and the card drawn this
/// turn. Immutable; every change returns a new arrangement.
///
/// The arrangement never moves a card to another group unless asked to,
/// with two exceptions: a drawn card becomes its own last group, and joins
/// the last loose group on discard when it was never moved.
final class HandArrangement {
  HandArrangement._(List<List<Card>> groups, this.fresh, this._freshMoved)
    : groups = List.unmodifiable([
        for (final g in groups)
          if (g.isNotEmpty) List<Card>.unmodifiable(g),
      ]);

  /// The melds of the lowest-deadwood way, then one group of the loose cards
  /// sorted by rank, then suit.
  factory HandArrangement.sorted(Iterable<Card> hand) =>
      HandArrangement._(_groupsOf(meldChoices(hand).first), null, false);

  /// The groups in your order; none is empty.
  final List<List<Card>> groups;

  /// The card drawn this turn, until you discard.
  final Card? fresh;

  /// Whether [fresh] was moved or sorted since it was drawn.
  final bool _freshMoved;

  /// Every card, group by group.
  List<Card> get cards => [for (final g in groups) ...g];

  /// The ways to group these cards, lowest deadwood first.
  late final List<MeldResult> ways = meldChoices(cards);

  /// Points of all cards in groups that are not melds.
  int get deadwoodPoints => [
    for (final g in groups)
      if (!isMeld(g)) ...g,
  ].fold(0, (sum, c) => sum + c.points);

  /// This arrangement following a new [hand].
  ///
  /// One card added: it becomes the last group and [fresh]. Cards removed
  /// and none added: they go, and an unmoved [fresh] joins the end of the
  /// last other group that is not a meld. Anything else: a new hand, sorted.
  HandArrangement withHand(List<Card> hand) {
    final now = hand.toSet();
    final before = cards.toSet();
    final added = now.difference(before);
    final removed = before.difference(now);
    if (added.isEmpty && removed.isEmpty) return this;
    if (added.length == 1 && removed.isEmpty) {
      return HandArrangement._(
        [...groups, added.toList()],
        added.single,
        false,
      );
    }
    if (added.isNotEmpty) return HandArrangement.sorted(hand);

    final kept = [
      for (final g in groups) [...g.where(now.contains)],
    ]..removeWhere((g) => g.isEmpty);
    final f = fresh;
    if (f != null && now.contains(f) && !_freshMoved) {
      final own = kept.indexWhere((g) => g.contains(f));
      final target = kept.lastIndexWhere(
        (g) => !identical(g, kept[own]) && !isMeld(g),
      );
      if (target >= 0) {
        kept[own].remove(f);
        kept[target].add(f);
      }
    }
    return HandArrangement._(kept, null, false);
  }

  /// [card] moved next to [beside]: after it when [after], else before it.
  HandArrangement move(Card card, {required Card beside, required bool after}) {
    _checkHolds(card);
    _checkHolds(beside);
    if (card == beside) return this;
    final next = _without(card);
    for (final g in next) {
      final i = g.indexOf(beside);
      if (i >= 0) g.insert(after ? i + 1 : i, card);
    }
    return HandArrangement._(next, fresh, _freshMoved || card == fresh);
  }

  /// [card] moved to a new group of its own, the last.
  HandArrangement moveToNewGroup(Card card) {
    _checkHolds(card);
    return HandArrangement._(
      [
        ..._without(card),
        [card],
      ],
      fresh,
      _freshMoved || card == fresh,
    );
  }

  /// The next of [ways] when the groups are exactly one of them, otherwise
  /// the first.
  HandArrangement sortNext() {
    final current = ways.indexWhere(_isShownAs);
    final way = ways[(current + 1) % ways.length];
    return HandArrangement._(_groupsOf(way), fresh, fresh != null);
  }

  bool _isShownAs(MeldResult way) {
    final melds = {for (final m in way.melds) _key(m)};
    var loose = 0;
    for (final g in groups) {
      if (melds.remove(_key(g))) continue;
      if (++loose > 1 || !_sameCards(g, way.deadwood)) return false;
    }
    return melds.isEmpty && (loose == 1 || way.deadwood.isEmpty);
  }

  static String _key(List<Card> cards) => sortCards(cards).join(' ');

  static bool _sameCards(List<Card> a, List<Card> b) =>
      a.length == b.length && a.toSet().containsAll(b);

  static List<List<Card>> _groupsOf(MeldResult way) => [
    ...way.melds,
    sortCards(way.deadwood),
  ];

  List<List<Card>> _without(Card card) => [
    for (final g in groups) [...g.where((c) => c != card)],
  ]..removeWhere((g) => g.isEmpty);

  void _checkHolds(Card card) {
    if (!groups.any((g) => g.contains(card))) {
      throw ArgumentError.value(card, 'card', 'not in the hand');
    }
  }

  @override
  bool operator ==(Object other) =>
      other is HandArrangement &&
      other.fresh == fresh &&
      other._freshMoved == _freshMoved &&
      _text(other.groups) == _text(groups);

  @override
  int get hashCode => Object.hash(fresh, _freshMoved, _text(groups));

  static String _text(List<List<Card>> groups) =>
      groups.map((g) => g.join(' ')).join(' / ');
}
