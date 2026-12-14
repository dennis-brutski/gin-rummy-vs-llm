import 'card.dart';

/// An arrangement of a hand: disjoint melds plus the leftover deadwood.
final class MeldResult {
  const MeldResult(this.melds, this.deadwood);

  final List<List<Card>> melds;
  final List<Card> deadwood;

  /// Sum of the deadwood cards' points.
  int get deadwoodPoints => deadwood.fold(0, (sum, c) => sum + c.points);
}

/// The arrangement with the least deadwood points; ties go to fewer deadwood
/// cards.
MeldResult bestMelds(Iterable<Card> hand) {
  MeldResult? best;
  for (final r in allArrangements(hand)) {
    if (best == null ||
        r.deadwoodPoints < best.deadwoodPoints ||
        (r.deadwoodPoints == best.deadwoodPoints &&
            r.deadwood.length < best.deadwood.length)) {
      best = r;
    }
  }
  return best!;
}

/// Every way to group [hand] in which no loose card could still join a meld,
/// lowest deadwood points first, then fewest deadwood cards. Each meld is
/// sorted by rank, then suit. Never empty.
///
/// A grouping is left out when its loose cards hold a meld, a loose card
/// extends a chosen meld, or two chosen melds form one run together.
List<MeldResult> meldChoices(Iterable<Card> hand) {
  final ways = <(int, MeldResult)>[];
  var index = 0;
  for (final r in allArrangements(hand)) {
    final i = index++;
    if (_candidateMelds(r.deadwood).isNotEmpty) continue;
    if (r.deadwood.any((c) => r.melds.any((m) => isMeld([...m, c])))) {
      continue;
    }
    var joined = false;
    for (var a = 0; a < r.melds.length && !joined; a++) {
      for (var b = a + 1; b < r.melds.length && !joined; b++) {
        joined = isMeld([...r.melds[a], ...r.melds[b]]);
      }
    }
    if (joined) continue;
    ways.add((
      i,
      MeldResult(
        List.unmodifiable([
          for (final m in r.melds) List<Card>.unmodifiable(sortCards(m)),
        ]),
        r.deadwood,
      ),
    ));
  }
  ways.sort((x, y) {
    final (i, a) = x;
    final (j, b) = y;
    var c = a.deadwoodPoints.compareTo(b.deadwoodPoints);
    if (c == 0) c = a.deadwood.length.compareTo(b.deadwood.length);
    return c != 0 ? c : i.compareTo(j);
  });
  return [for (final (_, r) in ways) r];
}

/// Orders [a] and [b] by rank, then suit.
int compareCards(Card a, Card b) => a.rank != b.rank
    ? a.rank.compareTo(b.rank)
    : a.suit.index.compareTo(b.suit.index);

/// [cards] sorted by rank, then suit.
List<Card> sortCards(Iterable<Card> cards) =>
    cards.toList()..sort(compareCards);

/// Every arrangement of disjoint melds in [hand], the empty one included.
Iterable<MeldResult> allArrangements(Iterable<Card> hand) sync* {
  final cards = hand.toList();
  final candidates = _candidateMelds(cards);
  final chosen = <List<Card>>[];
  final used = <Card>{};

  Iterable<MeldResult> search(int from) sync* {
    yield MeldResult(
      List.unmodifiable(chosen),
      List.unmodifiable(cards.where((c) => !used.contains(c))),
    );
    for (var i = from; i < candidates.length; i++) {
      final meld = candidates[i];
      if (meld.any(used.contains)) continue;
      chosen.add(meld);
      used.addAll(meld);
      yield* search(i + 1);
      chosen.removeLast();
      used.removeAll(meld);
    }
  }

  yield* search(0);
}

/// Whether [cards] form a set (3–4 of a rank) or a run (3+ consecutive ranks
/// in one suit, ace low).
bool isMeld(List<Card> cards) {
  if (cards.length < 3 || cards.toSet().length != cards.length) return false;
  if (cards.every((c) => c.rank == cards.first.rank)) return cards.length <= 4;
  if (!cards.every((c) => c.suit == cards.first.suit)) return false;
  final ranks = cards.map((c) => c.rank).toList()..sort();
  for (var i = 1; i < ranks.length; i++) {
    if (ranks[i] != ranks[i - 1] + 1) return false;
  }
  return true;
}

/// Every set and run in [cards], sub-melds included, in a fixed order.
List<List<Card>> _candidateMelds(List<Card> cards) {
  final unique = cards.toSet();
  final result = <List<Card>>[];

  // Sets: every subset of size 3 or 4 of each rank group.
  for (var rank = 1; rank <= 13; rank++) {
    final group = [
      for (final suit in Suit.values)
        if (unique.contains(Card(rank, suit))) Card(rank, suit),
    ];
    if (group.length == 4) result.add(group);
    if (group.length >= 3) {
      for (var skip = 0; skip < group.length; skip++) {
        if (group.length == 3 && skip > 0) break;
        result.add([
          for (var i = 0; i < group.length; i++)
            if (group.length == 3 || i != skip) group[i],
        ]);
      }
    }
  }

  // Runs: every stretch of 3+ consecutive ranks within a suit.
  for (final suit in Suit.values) {
    for (var start = 1; start <= 11; start++) {
      final run = <Card>[];
      for (var rank = start; rank <= 13; rank++) {
        final card = Card(rank, suit);
        if (!unique.contains(card)) break;
        run.add(card);
        if (run.length >= 3) result.add(List.of(run));
      }
    }
  }
  return result;
}
