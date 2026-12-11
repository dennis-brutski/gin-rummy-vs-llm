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
}

/// The defender arrangement plus lay-offs onto [knockerMelds] with the lowest
/// final deadwood.
({MeldResult melds, List<Card> laidOff}) layOff(
  List<Card> defenderHand,
  List<List<Card>> knockerMelds,
) {
  ({MeldResult melds, List<Card> laidOff})? best;
  for (final arrangement in allArrangements(defenderHand)) {
    final targets = [for (final m in knockerMelds) List.of(m)];
    final deadwood = List.of(arrangement.deadwood);
    final laidOff = <Card>[];
    var changed = true;
    while (changed) {
      changed = false;
      for (final card in List.of(deadwood)) {
        for (final meld in targets) {
          if (isMeld([...meld, card])) {
            meld.add(card);
            deadwood.remove(card);
            laidOff.add(card);
            changed = true;
            break;
          }
        }
      }
    }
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

/// Scores a hand ended by [kind] (not [EndKind.draw]; use
/// [HandResult.drawn]). [knockerHand] is the 10 cards after the discard, 11
/// for big gin.
HandResult scoreHand({
  required int knocker,
  required List<Card> knockerHand,
  required List<Card> defenderHand,
  required EndKind kind,
}) {
  if (kind == EndKind.draw) {
    throw ArgumentError.value(kind, 'kind', 'use HandResult.drawn');
  }
  final knockerMelds = bestMelds(knockerHand);
  final defender = 1 - knocker;

  if (kind == EndKind.gin || kind == EndKind.bigGin) {
    final defenderMelds = bestMelds(defenderHand);
    final bonus = kind == EndKind.gin ? 25 : 31;
    return HandResult(
      kind: kind,
      winner: knocker,
      points: bonus + defenderMelds.deadwoodPoints,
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
        ? knockerDeadwood - defenderDeadwood + 25
        : defenderDeadwood - knockerDeadwood,
    undercut: undercut,
    knocker: knocker,
    knockerMelds: knockerMelds,
    defenderMelds: laid.melds,
    laidOff: laid.laidOff,
  );
}
