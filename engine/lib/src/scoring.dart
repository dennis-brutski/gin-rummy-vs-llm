import 'card.dart';
import 'melds.dart';

/// How a hand ended.
enum EndKind { knock, gin, bigGin, draw }

/// The outcome of one hand.
final class HandResult {
  const HandResult({
    required this.kind,
    required this.winner,
    required this.points,
    required this.undercut,
    required this.knocker,
    required this.knockerMelds,
    required this.defenderMelds,
    required this.laidOff,
  });

  /// A hand that ran out of stock: nobody scores.
  static const HandResult drawn = HandResult(
    kind: EndKind.draw,
    winner: null,
    points: 0,
    undercut: false,
    knocker: null,
    knockerMelds: null,
    defenderMelds: null,
    laidOff: [],
  );

  final EndKind kind;

  /// Seat 0 or 1; null on a draw.
  final int? winner;
  final int points;
  final bool undercut;
  final int? knocker;
  final MeldResult? knockerMelds;

  /// The defender's arrangement after lay-offs.
  final MeldResult? defenderMelds;
  final List<Card> laidOff;

  /// The part of [points] given for how the hand ended; the rest is deadwood.
  int get bonus => _bonus(kind, undercut: undercut);
}

int _bonus(EndKind kind, {required bool undercut}) => switch (kind) {
  EndKind.gin => 25,
  EndKind.bigGin => 31,
  EndKind.knock => undercut ? 25 : 0,
  EndKind.draw => 0,
};

/// The defender arrangement plus lay-offs onto [knockerMelds] with the lowest
/// final deadwood.
({MeldResult melds, List<Card> laidOff}) layOff(
  List<Card> defenderHand,
  List<List<Card>> knockerMelds,
) {
  ({MeldResult melds, List<Card> laidOff})? best;
  for (final arrangement in allArrangements(defenderHand)) {
    final laidOff = _bestLayOffs(arrangement.deadwood, knockerMelds);
    final deadwood = [
      for (final c in arrangement.deadwood)
        if (!laidOff.contains(c)) c,
    ];
    final result = MeldResult(arrangement.melds, List.unmodifiable(deadwood));
    if (best == null ||
        result.deadwoodPoints < best.melds.deadwoodPoints ||
        (result.deadwoodPoints == best.melds.deadwoodPoints &&
            result.deadwood.length < best.melds.deadwood.length)) {
      best = (melds: result, laidOff: List.unmodifiable(laidOff));
    }
  }
  return best!;
}

/// The cards of [deadwood], in laying order, whose lay-off onto [targets]
/// leaves the lowest deadwood points; ties go to more cards laid off.
///
/// Searches every sequence of lay-offs, since a card may fit several melds
/// and only one choice may let further cards follow.
List<Card> _bestLayOffs(List<Card> deadwood, List<List<Card>> targets) {
  var best = <Card>[];
  var bestPoints = 0;
  final seen = <String>{};

  void search(List<List<Card>> melds, List<Card> laid) {
    final key = [
      for (final m in melds)
        (m.map((c) => c.toString()).toList()..sort()).join(),
    ].join('|');
    if (!seen.add(key)) return;
    final points = laid.fold(0, (sum, c) => sum + c.points);
    if (points > bestPoints ||
        (points == bestPoints && laid.length > best.length)) {
      best = List.of(laid);
      bestPoints = points;
    }
    for (final card in deadwood) {
      if (laid.contains(card)) continue;
      for (var i = 0; i < melds.length; i++) {
        final extended = [...melds[i], card];
        if (!isMeld(extended)) continue;
        search([...melds]..[i] = extended, [...laid, card]);
      }
    }
  }

  search([for (final m in targets) List.of(m)], const []);
  return best;
}

/// Scores a hand ended by [kind] (not [EndKind.draw]; use
/// [HandResult.drawn]). [knockerHand] is the 10 cards after the discard, 11
/// for big gin. [knockerMelds], for [EndKind.knock] only, are the melds the
/// knocker chose to lay down (valid, disjoint, from [knockerHand]); without
/// them the knocker lays down the lowest-deadwood grouping.
HandResult scoreHand({
  required int knocker,
  required List<Card> knockerHand,
  required List<Card> defenderHand,
  required EndKind kind,
  List<List<Card>>? knockerMelds,
}) {
  if (kind == EndKind.draw) {
    throw ArgumentError.value(kind, 'kind', 'use HandResult.drawn');
  }
  final chosen = kind == EndKind.knock ? knockerMelds : null;
  final knockerResult = chosen == null
      ? bestMelds(knockerHand)
      : _withMelds(knockerHand, chosen);
  return _score(knocker, knockerResult, defenderHand, kind);
}

/// [hand] grouped into [melds], the other cards loose.
MeldResult _withMelds(List<Card> hand, List<List<Card>> melds) {
  final used = {for (final m in melds) ...m};
  return MeldResult(
    List.unmodifiable([for (final m in melds) List<Card>.unmodifiable(m)]),
    List.unmodifiable([
      for (final c in hand)
        if (!used.contains(c)) c,
    ]),
  );
}

HandResult _score(
  int knocker,
  MeldResult knockerMelds,
  List<Card> defenderHand,
  EndKind kind,
) {
  final defender = 1 - knocker;

  if (kind == EndKind.gin || kind == EndKind.bigGin) {
    final defenderMelds = bestMelds(defenderHand);
    return HandResult(
      kind: kind,
      winner: knocker,
      points: _bonus(kind, undercut: false) + defenderMelds.deadwoodPoints,
      undercut: false,
      knocker: knocker,
      knockerMelds: knockerMelds,
      defenderMelds: defenderMelds,
      laidOff: const [],
    );
  }

  final laid = layOff(defenderHand, knockerMelds.melds);
  final knockerDeadwood = knockerMelds.deadwoodPoints;
  final defenderDeadwood = laid.melds.deadwoodPoints;
  final undercut = defenderDeadwood <= knockerDeadwood;
  return HandResult(
    kind: kind,
    winner: undercut ? defender : knocker,
    points: undercut
        ? knockerDeadwood - defenderDeadwood + _bonus(kind, undercut: undercut)
        : defenderDeadwood - knockerDeadwood,
    undercut: undercut,
    knocker: knocker,
    knockerMelds: knockerMelds,
    defenderMelds: laid.melds,
    laidOff: laid.laidOff,
  );
}
