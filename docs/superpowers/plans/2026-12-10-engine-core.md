# Engine Core Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A pure-Dart gin rummy engine (rules, melds, scoring, game flow), the Random and Greedy bots, and a headless simulator that plays bots against each other on the PC.

**Architecture:** A standalone Dart package `engine/` (package name `gin_engine`) with no Flutter import, no clock and no I/O in `lib/src/`. The game is an immutable `GameState` advanced by `apply(state, action)`; all randomness comes from a seed. Players see only a `PlayerView` and must return one of the legal actions. The Flutter app (later plan) depends on this package by path.

**Tech Stack:** Dart 3.14 (from the Flutter 3.50 SDK at `~/git/flutter`), `package:test`. No other dependencies.

**Spec:** `docs/superpowers/specs/2026-12-10-gin-rummy-vs-llm-design.md` (sections Game rules, Players, Engine bots, Testing).

This is plan 1 of 4: engine core → LLM player and decision log → Flutter app → Teacher bot and evaluation runner.

## Global Constraints

- Package skeletons already exist (`pubspec.yaml` with every dependency this plan needs, `pubspec.lock`, `analysis_options.yaml`, an empty library file). Agents have no network, so they never add or change dependencies; if one seems needed, stop and say so.
- Engine code has no Flutter import, no `DateTime.now()`, no `dart:io` in `lib/src/` (the CLI in `bin/` may use `dart:io`).
- Randomness only from `dart:math` `Random(seed)` created from an explicit seed; same seed + same actions = same game.
- Rules, verbatim from the spec: 52 cards, 10 each. Ace low (A-2-3 is a run, Q-K-A is not). Face cards 10, ace 1, others pip value. Melds: sets of 3–4 of a kind, runs of 3+ in one suit. Knock when deadwood ≤ 10. Gin = 0 deadwood: bonus 25, defender may not lay off. Big gin (all 11 cards melded after the draw) = bonus 31. Undercut (defender's deadwood ≤ knocker's): defender scores the difference + 25. Only 2 cards left in the stock and no knock: hand is a draw. Game to 100; game bonus 100 plus 25 per hand won; no shutout bonus.
- First turn: non-dealer may take the upcard; if they decline, the dealer may; if both decline, the non-dealer draws from the stock.
- The engine computes the minimum-deadwood meld arrangement; players never arrange melds.
- Action ids are fixed strings (used later in LLM prompts): `draw stock`, `take discard 9♠`, `take upcard 9♠`, `pass`, `discard Q♠`, `knock, discarding K♦`, `gin, discarding 8♣`, `big gin`. Card text: rank `A 2…10 J Q K` + suit `♣ ♦ ♥ ♠`.
- My calls, beyond the spec (standard gin, change only with the owner): a card taken from the discard pile (or the upcard) may not be discarded in the same turn; the dealer alternates every hand, draws included; seat 1 deals the first hand, so seat 0 is the first non-dealer.

## Review Focus

1. A card that fits both a set and a run (7♠ in 7♠8♠9♠ and 7♥7♦7♠): the engine must pick the arrangement with the least deadwood. → Task 2 test `overlapping card goes where deadwood is lowest`.
2. Lay-offs that chain (9♠ then 10♠ onto 6♠7♠8♠) and no lay-offs at all after gin. → Task 3 tests `lay-offs chain on a run` and `no lay-offs on gin`.
3. Discarding the card just taken from the discard pile must not be legal. → Task 4 test `cannot discard the card just taken`.
4. Stock exhaustion exactly at 2 cards: the hand is a draw after that discard, not one turn later. → Task 4 test `hand is a draw when 2 cards remain after a discard`.
5. Both players decline the upcard: the non-dealer draws from the stock and the dealer does not get an extra draw. → Task 4 test `both pass: non-dealer draws from stock`.

---

### Task 1: Package and cards

**Files:**
- Create: `engine/lib/src/card.dart`
- Modify: `engine/lib/gin_engine.dart` (exists, empty)
- Test: `engine/test/card_test.dart`

**Interfaces:**
- Produces:
  - `enum Suit { clubs, diamonds, hearts, spades }` with `String get symbol` (`♣ ♦ ♥ ♠`).
  - `final class Card` with `final int rank` (1–13), `final Suit suit`, value equality and `hashCode`, `int get points` (ace 1, 2–10 pip, J/Q/K 10), `String toString()` (`A♠`, `10♦`, `K♥`), `static Card parse(String text)`, `static List<Card> parseAll(String spaceSeparated)`.
  - `List<Card> fullDeck()` – 52 cards, fixed order (suits in enum order, ranks ascending).
  - `gin_engine.dart` exports everything public from `lib/src/`.

- [ ] **Step 1: Check the package skeleton.** `engine/pubspec.yaml` (`gin_engine`, sdk `^3.14.0`, dev `test`, `lints`) and `analysis_options.yaml` exist; run `bash tool/check.sh` – expected: pass.

- [ ] **Step 2: Write the failing tests** in `engine/test/card_test.dart`:

```dart
test('points', () {
  expect(Card.parse('A♠').points, 1);
  expect(Card.parse('10♦').points, 10);
  expect(Card.parse('K♥').points, 10);
  expect(Card.parse('7♣').points, 7);
});
test('parse and print round-trip for the whole deck', () {
  for (final c in fullDeck()) {
    expect(Card.parse(c.toString()), c);
  }
});
test('deck has 52 distinct cards', () => expect(fullDeck().toSet().length, 52));
test('parseAll', () => expect(Card.parseAll('7♠ 8♠ 9♠'), [Card(7, Suit.spades), Card(8, Suit.spades), Card(9, Suit.spades)]));
test('parse rejects garbage', () => expect(() => Card.parse('1X'), throwsFormatException));
```

- [ ] **Step 3: Run** `cd engine && dart test test/card_test.dart` – expected: FAIL (Card not defined).
- [ ] **Step 4: Implement** `engine/lib/src/card.dart` and the export file.
- [ ] **Step 5: Run** `dart test test/card_test.dart` – expected: all pass. `dart analyze` – expected: No issues found.
- [ ] **Step 6: Commit** `git add engine && git commit -m "engine: package and cards"`

### Task 2: Melds and deadwood

**Files:**
- Create: `engine/lib/src/melds.dart`
- Test: `engine/test/melds_test.dart`

**Interfaces:**
- Consumes: `Card`, `Suit`.
- Produces:
  - `final class MeldResult` with `final List<List<Card>> melds`, `final List<Card> deadwood`, `int get deadwoodPoints`.
  - `MeldResult bestMelds(Iterable<Card> hand)` – minimum `deadwoodPoints`; ties broken by fewer deadwood cards.
  - `Iterable<MeldResult> allArrangements(Iterable<Card> hand)` – every arrangement of disjoint melds (including the empty one), used by lay-off search.
  - `bool isMeld(List<Card> cards)`.

- [ ] **Step 1: Write the failing tests:**

```dart
MeldResult m(String h) => bestMelds(Card.parseAll(h));
test('run and set', () {
  final r = m('7♠ 8♠ 9♠ K♥ K♦ K♣ 2♦ 3♦ 4♣ J♥');
  expect(r.deadwoodPoints, 19);
  expect(r.melds.length, 2);
});
test('ace is low, Q-K-A is not a run', () {
  expect(m('A♥ 2♥ 3♥').deadwoodPoints, 0);
  expect(m('Q♥ K♥ A♥').deadwoodPoints, 21);
});
test('overlapping card goes where deadwood is lowest', () {
  // 7♠ can join the run 7♠8♠9♠ or the set 7♥7♦7♠; both melds cannot hold it.
  // Run uses it: set breaks, deadwood 7+7 = 14. Set uses it: run breaks, deadwood 8+9 = 17.
  expect(m('7♠ 8♠ 9♠ 7♥ 7♦').deadwoodPoints, 14);
});
test('four of a kind and long run', () {
  expect(m('5♣ 5♦ 5♥ 5♠ 9♣ 10♣ J♣ Q♣ K♣ A♦').deadwoodPoints, 1);
});
test('spike positions', () {
  expect(m('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥').deadwoodPoints, 2); // after discarding K♦
  expect(m('A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 10♦ J♦ Q♦').deadwoodPoints, 0); // gin after discarding 8♣
});
test('no melds', () => expect(m('4♠ 9♦ Q♣ 2♣ J♦').deadwoodPoints, 4 + 9 + 10 + 2 + 10));
test('random hands: melds are disjoint, valid, and cover the hand', () {
  final rnd = Random(1);
  for (var i = 0; i < 500; i++) {
    final hand = (fullDeck()..shuffle(rnd)).take(11).toList();
    final r = bestMelds(hand);
    final used = [...r.melds.expand((x) => x), ...r.deadwood];
    expect(used.toSet(), hand.toSet());
    expect(used.length, hand.length);
    expect(r.melds.every(isMeld), isTrue);
    expect(r.deadwoodPoints, greaterThanOrEqualTo(0));
  }
});
```

- [ ] **Step 2: Run** `dart test test/melds_test.dart` – expected: FAIL.
- [ ] **Step 3: Implement** `melds.dart`. Approach: list every candidate meld in the hand (each set of 3, each 3-subset of a 4-set, the 4-set; every run of length ≥ 3 inside each suit's consecutive stretches, all sub-runs), then depth-first search over candidates in a fixed order, adding a candidate only if disjoint from those chosen, tracking the arrangement with the lowest deadwood. Hands are at most 11 cards, so plain backtracking is fast enough; no memoisation needed unless Task 6's simulator shows it is slow.
- [ ] **Step 4: Run** the tests – expected: all pass.
- [ ] **Step 5: Commit** `git commit -m "engine: minimum-deadwood melds"` (add the two files).

### Task 3: Lay-offs and hand scoring

**Files:**
- Create: `engine/lib/src/scoring.dart`
- Test: `engine/test/scoring_test.dart`

**Interfaces:**
- Consumes: `bestMelds`, `allArrangements`, `isMeld`.
- Produces:
  - `enum EndKind { knock, gin, bigGin, draw }`.
  - `final class HandResult` with `final EndKind kind`, `final int? winner` (seat 0/1, null on draw), `final int points`, `final bool undercut`, `final int? knocker`, `final MeldResult? knockerMelds`, `final MeldResult? defenderMelds` (after lay-offs), `final List<Card> laidOff`, plus `static const HandResult drawn`.
  - `({MeldResult melds, List<Card> laidOff}) layOff(List<Card> defenderHand, List<List<Card>> knockerMelds)` – the defender arrangement plus lay-offs with the lowest final deadwood.
  - `HandResult scoreHand({required int knocker, required List<Card> knockerHand, required List<Card> defenderHand, required EndKind kind})` – `knockerHand` is the 10 cards after the discard (11 for big gin).

- [ ] **Step 1: Write the failing tests:**

```dart
List<Card> h(String s) => Card.parseAll(s);
test('knock wins by the difference', () {
  final r = scoreHand(knocker: 0, kind: EndKind.knock,
      knockerHand: h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥'),     // deadwood 2
      defenderHand: h('K♥ K♦ Q♥ Q♦ 4♦ 7♦ 8♥ 3♥ 6♠ J♠'));    // no melds, no lay-offs: 78
  expect((r.winner, r.points, r.undercut), (0, 76, false));
});
test('undercut on equal deadwood', () {
  final r = scoreHand(knocker: 0, kind: EndKind.knock,
      knockerHand: h('A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 8♦'),     // 8
      defenderHand: h('7♥ 7♦ 7♣ 2♦ 3♦ 4♦ J♥ Q♥ K♥ 8♠'));    // three melds, 8♠ left: 8
  expect((r.winner, r.points, r.undercut), (1, 25, true));
});
test('lay-offs chain on a run', () {
  final r = layOff(h('9♠ 10♠ K♦'), [h('6♠ 7♠ 8♠')]);
  expect(r.laidOff.toSet(), h('9♠ 10♠').toSet());
  expect(r.melds.deadwoodPoints, 10);
});
test('lay-off onto a set', () {
  expect(layOff(h('5♠ Q♦'), [h('5♥ 5♦ 5♣')]).laidOff, h('5♠'));
});
test('no lay-offs on gin', () {
  final r = scoreHand(knocker: 1, kind: EndKind.gin,
      knockerHand: h('6♠ 7♠ 8♠ K♥ K♦ K♣ 2♦ 3♦ 4♦ 5♦'),
      defenderHand: h('9♠ 10♠ 2♣ 3♣ 4♣ 7♥ 8♥ Q♣ J♦ A♥'));  // run 2♣3♣4♣, deadwood 55; 9♠ 10♠ would lay off on a knock
  expect(r.laidOff, isEmpty);
  expect((r.winner, r.points), (1, 25 + 55));
});
test('big gin', () {
  final r = scoreHand(knocker: 0, kind: EndKind.bigGin,
      knockerHand: h('6♠ 7♠ 8♠ K♥ K♦ K♣ 2♦ 3♦ 4♦ 5♦ 6♦'),
      defenderHand: h('9♠ 10♠ 2♣ 3♣ 4♣ 7♥ 8♥ Q♣ J♦ A♥'));
  expect((r.winner, r.points), (0, 31 + 55));
});
```


- [ ] **Step 2: Run** `dart test test/scoring_test.dart` – expected: FAIL.
- [ ] **Step 3: Implement** `scoring.dart`. `layOff`: for each defender arrangement from `allArrangements`, repeatedly try every deadwood card against every knocker meld (extended by cards already laid off) with `isMeld([...meld, card])`, until nothing changes; keep the arrangement with the lowest final deadwood. Undercut test is `defenderDeadwood <= knockerDeadwood` and applies only to `EndKind.knock`.
- [ ] **Step 4: Run** – expected: all pass.
- [ ] **Step 5: Commit** `git commit -m "engine: lay-offs and hand scoring"`.

### Task 4: Game state, actions and turn flow

**Files:**
- Create: `engine/lib/src/actions.dart`, `engine/lib/src/game.dart`
- Test: `engine/test/game_test.dart`

**Interfaces:**
- Consumes: `Card`, `fullDeck`, `bestMelds`, `scoreHand`, `HandResult`, `EndKind`.
- Produces:
  - `sealed class Action` with `String get id` (exact strings in Global Constraints) and value equality; subclasses `DrawStock()`, `TakeDiscard(Card card)`, `TakeUpcard(Card card)`, `PassUpcard()`, `Discard(Card card)`, `Knock(Card discard)`, `Gin(Card discard)`, `BigGin()`.
  - `enum Phase { upcard, draw, discard, handOver, gameOver }`.
  - `final class GameState` (immutable; lists exposed unmodifiable) with `seed`, `handNo` (1-based), `dealer`, `turn`, `phase`, `hands` (`List<List<Card>>`, index = seat), `stock` (top = last), `discardPile` (top = last), `scores` (`List<int>`), `handsWon` (`List<int>`), `history` (`List<({int seat, Action action})>`, current hand only), `takenThisTurn` (`Card?`), `lastHand` (`HandResult?`), `finalScores` (`List<int>?`, set at game over, bonuses included).
  - `GameState newGame(int seed)` – deals hand 1 (seat 1 deals), 10 cards each, upcard on the discard pile, phase `upcard`, turn = non-dealer.
  - `List<Action> legalActions(GameState s)` – for `s.turn`; empty in `handOver`/`gameOver`.
  - `GameState apply(GameState s, Action a)` – throws `ArgumentError` if `a` is not in `legalActions(s)`.
  - `GameState nextHand(GameState s)` – from `handOver`: new deal with `Random(seed * 1000 + handNo + 1)` shuffle, dealer switches.
  - `int cardsInPlay(GameState s)` – sum of hands, stock and discard pile (always 52).

- [ ] **Step 1: Write the failing tests.** Tests that need a specific position use a named constructor `GameState.debug({...})` in `game.dart` taking every field (doc comment: tests and position sets only):

```dart
test('new game deals 10 + 10, one upcard, 31 in stock', () {
  final s = newGame(42);
  expect([s.hands[0].length, s.hands[1].length, s.discardPile.length, s.stock.length], [10, 10, 1, 31]);
  expect((s.phase, s.turn, s.dealer), (Phase.upcard, 0, 1));
});
test('same seed, same deal', () => expect(newGame(7).hands, newGame(7).hands));
test('upcard taken: discard phase, 11 cards', () {
  final s = newGame(42); final up = s.discardPile.last;
  final t = apply(s, TakeUpcard(up));
  expect((t.phase, t.turn, t.hands[0].length), (Phase.discard, 0, 11));
});
test('both pass: non-dealer draws from stock', () {
  var s = apply(newGame(42), PassUpcard());
  expect((s.phase, s.turn), (Phase.upcard, 1));
  s = apply(s, PassUpcard());
  expect((s.phase, s.turn), (Phase.draw, 0));
  expect(legalActions(s), [DrawStock()]);
});
test('cannot discard the card just taken', () {
  final s = newGame(42); final up = s.discardPile.last;
  final t = apply(s, TakeUpcard(up));
  expect(legalActions(t).whereType<Discard>().map((d) => d.card), isNot(contains(up)));
});
test('knock and gin offered only when deadwood allows', () { /* GameState.debug with hand from Task 2 'spike positions' after a draw: knock, discarding K♦ and knock, discarding 2♥ legal; no knock for discarding A♠ */ });
test('hand is a draw when 2 cards remain after a discard', () { /* GameState.debug with stock of 3: draw stock → stock 2 → discard → phase handOver, lastHand.kind == EndKind.draw, scores unchanged */ });
test('knock ends the hand and adds points', () { /* GameState.debug: apply Knock → handOver, scores[knocker] += lastHand.points */ });
test('reaching 100 ends the game with bonuses', () { /* GameState.debug with scores [90, 20], handsWon [3, 1]; knock worth 15 → gameOver, finalScores [105 + 100 + 4*25, 20 + 1*25] */ });
test('illegal action throws', () => expect(() => apply(newGame(1), DrawStock()), throwsArgumentError));
test('action ids', () {
  expect(Knock(Card.parse('K♦')).id, 'knock, discarding K♦');
  expect(TakeDiscard(Card.parse('9♠')).id, 'take discard 9♠');
  expect(DrawStock().id, 'draw stock');
});
```

The commented tests are part of this step: write each with `GameState.debug` and the exact expectations in the comment.

- [ ] **Step 2: Run** `dart test test/game_test.dart` – expected: FAIL.
- [ ] **Step 3: Implement** `actions.dart` and `game.dart`. Rules for `legalActions` by phase: `upcard` → `[TakeUpcard(top), PassUpcard()]`; `draw` → `[DrawStock(), TakeDiscard(top)]` (only `DrawStock` right after both passed, i.e. when `history` ends with two `PassUpcard`); `discard` → `BigGin()` if `bestMelds(hand)` of 11 has 0 deadwood, then for each card except `takenThisTurn`: `Discard(c)`, plus `Gin(c)` if the remaining 10 have 0 deadwood, else `Knock(c)` if ≤ 10. After `Discard`: if `stock.length <= 2` → hand ends as a draw; else turn passes, phase `draw`. After `Knock`/`Gin`/`BigGin`: `scoreHand`, update `scores` and `handsWon`, then `gameOver` (with `finalScores`) if a score ≥ 100, else `handOver`.
- [ ] **Step 4: Run** – expected: all pass.
- [ ] **Step 5: Commit** `git commit -m "engine: game state and turn flow"`.

### Task 5: Player view, Player interface, Random bot and game invariants

**Files:**
- Create: `engine/lib/src/view.dart`, `engine/lib/src/player.dart`, `engine/lib/src/bots/random_player.dart`, `engine/lib/src/match.dart`
- Test: `engine/test/invariants_test.dart`

**Interfaces:**
- Consumes: `GameState`, `legalActions`, `apply`, `nextHand`, `cardsInPlay`, `Action`.
- Produces:
  - `final class PlayerView` with `seat`, `hand`, `discardPile`, `stockCount`, `history`, `scores`, `phase`, `handNo`, `takenThisTurn`. Never the opponent's hand or the stock.
  - `PlayerView viewFor(GameState s, int seat)`.
  - `final class Decision` with `final Action action`, `final String? reason`, `final Map<String, Object?> meta` (default const `{}`).
  - `abstract interface class Player { String get name; Future<Decision> decide(PlayerView view, List<Action> legal); }`
  - `final class RandomPlayer implements Player` – `RandomPlayer(int seed)`, name `random`.
  - `final class GameRecord` with `seed`, `List<String> players`, `int? winner`, `List<int> finalScores`, `int hands`, `List<HandResult> handResults`.
  - `Future<GameRecord> playGame(List<Player> players, int seed, {int maxHands = 200})` – loops `legalActions` → `decide(viewFor(...))` → `apply`, `nextHand` on `handOver`; throws `StateError` if a player returns an action not in `legal`; `winner` null only if `maxHands` is hit.

- [ ] **Step 1: Write the failing tests:**

```dart
test('random vs random: invariants hold for 300 games', () async {
  for (var seed = 0; seed < 300; seed++) {
    var s = newGame(seed);
    var steps = 0;
    while (s.phase != Phase.gameOver) {
      expect(cardsInPlay(s), 52);
      if (s.phase == Phase.handOver) { s = nextHand(s); continue; }
      final legal = legalActions(s);
      expect(legal, isNotEmpty);
      final v = viewFor(s, s.turn);
      expect(v.hand.toSet().intersection(s.hands[1 - s.turn].toSet()), isEmpty);
      final d = await RandomPlayer(seed * 31 + steps).decide(v, legal);
      final before = [...s.scores];
      s = apply(s, d.action);
      expect(s.scores[0] >= before[0] && s.scores[1] >= before[1], isTrue);
      expect(++steps, lessThan(20000));
    }
    expect(s.finalScores!.reduce(max), greaterThanOrEqualTo(100));
  }
});
test('view hides opponent hand and stock', () {
  final s = newGame(3);
  final v = viewFor(s, 0);
  expect(v.hand, s.hands[0]);
  expect(v.stockCount, s.stock.length);
});
test('playGame returns a winner', () async {
  final r = await playGame([RandomPlayer(1), RandomPlayer(2)], 5);
  expect(r.winner, isNotNull);
  expect(r.players, ['random', 'random']);
});
test('playGame rejects an illegal decision', () async {
  final cheat = _AlwaysDrawStock(); // test-local Player returning DrawStock() in every phase
  expect(() => playGame([cheat, RandomPlayer(1)], 5), throwsStateError);
});
```

- [ ] **Step 2: Run** `dart test test/invariants_test.dart` – expected: FAIL.
- [ ] **Step 3: Implement** the four files and export them.
- [ ] **Step 4: Run** `dart test` (whole suite) – expected: all pass.
- [ ] **Step 5: Commit** `git commit -m "engine: player view, players, random bot, playGame"`.

### Task 6: Greedy bot (the yardstick)

**Files:**
- Create: `engine/lib/src/bots/greedy_player.dart`
- Test: `engine/test/greedy_test.dart`

**Interfaces:**
- Consumes: `Player`, `Decision`, `PlayerView`, `Action` subclasses, `bestMelds`, `playGame`, `RandomPlayer`.
- Produces: `final class GreedyPlayer implements Player` (name `greedy`, deterministic, no constructor arguments).

Behaviour, from the spec: take the face-up card (upcard or discard) only if it strictly lowers best deadwood (best over its legal discards afterwards, compared with the current 10-card deadwood); otherwise pass / draw from stock. In the discard phase: `BigGin` if legal; else the discard that minimises resulting deadwood, ties to the higher-points card, then higher rank; if that discard leaves 0 → `Gin`, ≤ 10 → `Knock`, else `Discard`. No opponent modelling.

- [ ] **Step 1: Write the failing tests** (positions from the spike, built as `PlayerView` via `viewFor(GameState.debug(...), seat)`):

```dart
test('takes a discard that completes a run', ...);        // hand 7♠ 8♠ K♥ K♦ 2♣ 3♦ 5♥ 9♣ J♦ Q♣, top 9♠ → TakeDiscard(9♠)
test('draws from stock when the discard is useless', ...); // hand A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ 2♥ K♦, top Q♥ → DrawStock()
test('knocks with the best discard', ...);                 // 11 cards A♠ 2♠ 3♠ 5♥ 5♦ 5♣ 9♣ 10♣ J♣ 2♥ K♦ → Knock(K♦)
test('takes gin over knock', ...);                         // A♥ 2♥ 3♥ 4♥ 6♠ 6♦ 6♣ 10♦ J♦ Q♦ 8♣ → Gin(8♣)
test('discards the highest loose card', ...);              // 4♠ 5♠ 4♥ 9♦ 9♣ Q♣ K♠ 7♥ 2♣ 3♦ J♦ → Discard(K♠)
test('beats random in at least 95 of 100 games', () async {
  var wins = 0;
  for (var seed = 0; seed < 100; seed++) {
    final r = await playGame(seed.isEven ? [GreedyPlayer(), RandomPlayer(seed)] : [RandomPlayer(seed), GreedyPlayer()], seed);
    if (r.winner == (seed.isEven ? 0 : 1)) wins++;
  }
  expect(wins, greaterThanOrEqualTo(95));
});
```

Each `...` is a test with the exact hand and expected action in its comment.

- [ ] **Step 2: Run** `dart test test/greedy_test.dart` – expected: FAIL.
- [ ] **Step 3: Implement** `greedy_player.dart`.
- [ ] **Step 4: Run** – expected: all pass. If the 100-game test takes over 30 s, profile `bestMelds` and add memoisation keyed by the sorted hand.
- [ ] **Step 5: Commit** `git commit -m "engine: greedy bot"`.

### Task 7: Simulator CLI with confidence intervals

**Files:**
- Create: `engine/lib/src/stats.dart`, `engine/bin/simulate.dart`
- Test: `engine/test/stats_test.dart`

**Interfaces:**
- Consumes: `playGame`, `GreedyPlayer`, `RandomPlayer`, `GameRecord`.
- Produces:
  - `({double lo, double hi}) wilson(int wins, int n, {double z = 1.96})` – Wilson score interval.
  - CLI: `dart run bin/simulate.dart --p0 greedy --p1 random --games 1000 --seed 1` prints one summary line per player and, with `--out games.jsonl`, writes one JSON line per game (`seed`, `players`, `winner`, `finalScores`, `hands`). Seats alternate between games so neither player always plays first.

- [ ] **Step 1: Write the failing tests:**

```dart
test('wilson 50/100', () {
  final w = wilson(50, 100);
  expect(w.lo, closeTo(0.404, 0.001));
  expect(w.hi, closeTo(0.596, 0.001));
});
test('wilson edges', () {
  expect(wilson(0, 10).lo, 0);
  expect(wilson(10, 10).hi, closeTo(1, 1e-9));
});
```

- [ ] **Step 2: Run** `dart test test/stats_test.dart` – expected: FAIL.
- [ ] **Step 3: Implement** `stats.dart` and `bin/simulate.dart` (argument parsing by hand from `args`; no `package:args`). Summary line format: `greedy  wins 993/1000  99.3% [98.7–99.6]  avg points 187`.
- [ ] **Step 4: Run** `dart test` – expected: all pass. Then `dart run bin/simulate.dart --p0 greedy --p1 random --games 1000 --seed 1` – expected: greedy's interval lies above 95%. Then `--p0 greedy --p1 greedy` – expected: both intervals contain 50%.
- [ ] **Step 5: Commit** `git commit -m "engine: simulator CLI with Wilson intervals"`.
