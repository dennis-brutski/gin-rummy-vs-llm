# Play screen, your hand, your order: implementation plan

> **For agentic workers:** each task below becomes one factory issue. Tasks 1 and 3 are independent; task 2 needs 1; task 4 needs 2 and 3; task 5 needs 4. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** You arrange your own hand, see at once which card is new, and choose which melds you lay down when you knock.

**Architecture:** The engine lists every way to group a hand, and `Knock` can carry the chosen melds in its id, so saves and replays score the same; `legalActions` stays as it is. The app keeps your order in an immutable `HandArrangement` (no Flutter), which a new hand widget on the table screen draws, animates and changes by drag or tap.

**Tech Stack:** Flutter, Dart; no new package.

**Spec:** `docs/superpowers/specs/2026-12-14-play-screen-hand-design.md`. Look and feel: `docs/design/mockups/play-hand.html` (the approved prototype; the spec wins where they differ).

## Global Constraints

- No new package. No backward compatibility (nobody plays yet).
- `legalActions`, the prompts, the bots, the position files and every existing action id stay exactly as they are.
- Everything a drag does can also be done with taps.
- The app never moves a card to another group unless the player moves it or presses Sort. Exceptions: a drawn card becomes its own last group, and joins the loose cards on discard when it was never moved.
- `HandView` stays for the spectator and replay screens.
- Colours from `AppColors`; the green for melds is `#7FC8A0` (line) and `#A9DDBE` (label).
- Do not commit changed files under `screenshots/`: the factory cannot push images. The owner regenerates them after the last task.
- `bash tool/check.sh` passes at the end of every task.

## Review Focus

1. A saved game whose knock names melds that are not valid: the app starts a fresh game, as for any id that no longer replays (task 1 test).
2. A new hand is dealt, or the screen gets another controller, while a card is selected or being moved: the new hand starts sorted and shows no old card (task 4 test).
3. The opponent moves while you drag a card: the drag goes on and no card is lost (task 4 test).
4. A card dropped outside the hand and not on the discard pile: it returns to its place (task 4 test).
5. Two fast taps on the confirm button of the knock sheet, or the system back button while it is open: one knock, or none (task 5 test).

---

### Task 1: The engine: ways to group a hand, and a knock with chosen melds

**Files:**
- Modify: `engine/lib/src/melds.dart`, `engine/lib/src/actions.dart`, `engine/lib/src/game.dart`, `engine/lib/src/scoring.dart`
- Modify: `app/lib/src/game/game_controller.dart` (`act`, `_record`), `app/lib/src/game/game_store.dart` (`replaySteps`)
- Test: `engine/test/melds_test.dart`, `engine/test/game_test.dart`, `engine/test/scoring_test.dart`, `engine/test/invariants_test.dart`, `app/test/game_controller_test.dart`

**Interfaces:**
- Produces:
  - `List<MeldResult> meldChoices(Iterable<Card> hand)` in `melds.dart`: from `allArrangements`, those where (a) the loose cards contain no meld, (b) no loose card extends a chosen meld, (c) no two chosen melds form one run together. Order: deadwood points, then number of deadwood cards, then the order of `allArrangements` (`List.sort` is not stable, so compare the index too). Each meld sorted by rank, then suit. Never empty: a hand without melds gives one result with no melds.
  - `const Knock(Card discard, {List<List<Card>>? melds})`. `id` without melds: unchanged. With melds: `knock, discarding K♦, melding 2♥ 3♥ 4♥ / 7♦ 8♦ 9♦ 10♦`; cards in a meld sorted by rank then suit, melds sorted by their first card (rank, then suit), whatever order they were given in.
  - `actionFromId` reads that id back, and throws `FormatException` when it is not in exactly that form.
  - `bool isLegal(GameState s, Action a)` in `game.dart`.
  - `scoreHand(..., List<List<Card>>? knockerMelds)`: uses them instead of `bestMelds(knockerHand)`; only for `EndKind.knock`.
- `isLegal` is true for an action in `legalActions(s)`, and for a `Knock` with melds when `Knock(discard)` is in `legalActions(s)`, `melds` is not empty, each is a meld (`isMeld`), no card is used twice, all come from the hand without the discard, and the rest is worth 10 points or less.

- [ ] **Step 1: Write the failing tests.** Hand A is `A♠ 2♥ 3♥ 4♣ 4♥ 4♠ 7♦ 8♦ 9♦ 10♦`.
  - `meldChoices(A)`: two results, deadwood 6 (`4♣ 4♥ 4♠`, `7♦ 8♦ 9♦ 10♦`), then 9 (`2♥ 3♥ 4♥`, `7♦ 8♦ 9♦ 10♦`).
  - `meldChoices('3♥ 4♥ 5♥ 6♥ 7♥ 8♥')`: one result, with one meld of six cards.
  - `meldChoices('2♥ 5♣ 9♦')`: one result, no melds, deadwood 16.
  - Property, over hands dealt from seeds 1–200: the first result has the deadwood of `bestMelds`; in every result each card appears exactly once.
  - The id above for `Knock(K♦, melds: …)` given in another order; `actionFromId(id).id == id`; `actionFromId` throws for `knock, discarding K♦, melding 4♥ 3♥ 2♥`, `knock, discarding K♦, melding ` and `knock, discarding K♦, melding x`.
  - `isLegal`, in a position where the player to discard holds hand A and `K♦`: true for `Knock(K♦)` and for both groupings as melds; false when a meld is `2♥ 3♥`, when `4♥` is in two melds, when a meld holds a card not in hand or the discard, when the only meld is `4♣ 4♥ 4♠` (40 points left), and for `melds: []`. `apply` throws `ArgumentError` for the same.
  - Scoring hand A against `10♠ J♠ Q♠ K♣ K♦ K♥ 5♣ 5♦ 5♠ 8♣` with `scoreHand`: with the 4s the knocker wins 2; with the hearts run the defender undercuts and wins 26.
  - Scoring hand A against `10♠ J♠ Q♠ K♣ K♦ K♥ 6♣ 6♥ 6♠ 4♦`: with the 4s `laidOff` is `[4♦]` and the defender wins 31; with the hearts run `laidOff` is empty and the defender wins 30.
  - In Greedy self-play, seeds 1–20, no `Knock` in `legalActions` has `melds`.
  - App: in a saved game that ends in a knock with a choice, the replayed `lastHand` has the chosen melds and points; with the id's melds replaced by `2♥ 3♥`, `replaySteps` gives null. `GameController.act` accepts the knock with melds and still ignores illegal actions and any action while the opponent thinks.
- [ ] **Step 2: Run them:** `bash tool/check.sh test engine/test/melds_test.dart` (and the other files); expected: fail, `meldChoices` not defined.
- [ ] **Step 3: Implement** the interfaces. `apply`, `GameController.act`, `GameController._record` and `replaySteps` use `isLegal`; `replaySteps` gets its action from `actionFromId` and returns null on `FormatException`.
- [ ] **Step 4: Run all checks:** `bash tool/check.sh`; expected: all pass, with no test in `llm/` changed.
- [ ] **Step 5: Commit.**

---

### Task 2: HandArrangement, your order

**Files:**
- Create: `app/lib/src/game/hand_arrangement.dart` (imports only `gin_engine`)
- Test: `app/test/hand_arrangement_test.dart`

**Interfaces:**
- Consumes: `meldChoices`, `isMeld`, `MeldResult` (task 1).
- Produces an immutable class:
  - `factory HandArrangement.sorted(Iterable<Card> hand)`: the melds of `meldChoices(hand).first`, then one group of the loose cards sorted by rank, then suit; no empty group.
  - `List<List<Card>> get groups`, `List<Card> get cards`, `Card? get fresh` (the card drawn this turn)
  - `List<MeldResult> get ways` (`meldChoices(cards)`)
  - `int get deadwoodPoints`: points of all cards in groups that are not melds
  - `HandArrangement withHand(List<Card> hand)`
  - `HandArrangement move(Card card, {required Card beside, required bool after})`
  - `HandArrangement moveToNewGroup(Card card)`: the new group goes last
  - `HandArrangement sortNext()`

Rules of `withHand`:
- Nothing changed: returns `this`.
- One card added: it becomes the last group and `fresh`; nothing else moves.
- Cards removed, none added: they go, empty groups go, `fresh` becomes null. If `fresh` is still in the hand and was never moved or sorted, it joins the end of the last other group that is not a meld; without one it stays a group of its own.
- More than one card added: `HandArrangement.sorted(hand)` (a new hand).

Rules of `sortNext`: when the groups are exactly one of `ways` (its melds in any order, and at most one loose group with the rest), go to the next of `ways`, after the last to the first; otherwise go to the first. `fresh` stays the same card.

- [ ] **Step 1: Write the failing tests**, with hand A from task 1:
  - `sorted(A + K♦)`: groups `4♣ 4♥ 4♠`, `7♦ 8♦ 9♦ 10♦`, `A♠ 2♥ 3♥ K♦`; deadwood 16; two `ways`.
  - Drawing `Q♣`: a last group `[Q♣]`, `fresh == Q♣`, the other groups unchanged.
  - Then discarding `K♦`: last group `A♠ 2♥ 3♥ Q♣`, `fresh == null`. With `Q♣` moved before the discard, it stays where it was moved. With only melds besides it, it stays its own group.
  - Discarding the drawn card itself restores the groups from before the draw.
  - `move(4♥, beside: 3♥, after: true)`: groups `4♣ 4♠`, `7♦…`, `A♠ 2♥ 3♥ 4♥ K♦`; deadwood 28. Moving a card beside itself returns an equal arrangement. Moving the only card of a group removes the group.
  - `sortNext()` from the sorted hand gives the hearts run, again gives the 4s. From a hand changed by hand it gives the first way.
  - Property over 200 random sequences of draw, move, new group, sort and discard: `cards` is always exactly the hand, and no group is empty.
- [ ] **Step 2: Run them:** `bash tool/check.sh test app/test/hand_arrangement_test.dart`; expected: fail.
- [ ] **Step 3: Implement** the class.
- [ ] **Step 4: Run all checks:** `bash tool/check.sh`; expected: all pass.
- [ ] **Step 5: Commit.**

---

### Task 3: A card face you can read when it is covered

**Files:**
- Modify: `app/lib/src/ui/playing_card.dart` (`_Face`)
- Test: `app/test/playing_card_test.dart`

**Interfaces:**
- Produces: no new names. `PlayingCard` keeps its constructor, its 52:74 ratio and its semantics label (`10♦`).

The face, all sizes relative to the card's `width` and not scaled by the system text size: the rank (Space Grotesk, bold, `25/72` of the width) at the top left, inset `7/72`; the suit (`22/72`) right below it; a large suit (`34/72`) at the bottom right, inset `7/72`. All in the suit's colour. The rank has letter spacing `-0.04` of its font size, so `10` stays narrow.

- [ ] **Step 1: Write the failing tests:**
  - For `10♦` and `Q♠` at widths 72, 52 and 46: the rank and the small suit lie completely within the left half of the card, and within the card's height. Load `assets/fonts/SpaceGrotesk.ttf` in the test first (as `table_screen_test.dart` does for Inter): the default test font is much wider.
  - The rank is above the small suit; the large suit's right and bottom edges are inside the card.
  - All three are `AppColors.suitRed` for `10♦` and `AppColors.suitBlack` for `Q♠`.
- [ ] **Step 2: Run them:** `bash tool/check.sh test app/test/playing_card_test.dart`; expected: fail.
- [ ] **Step 3: Implement** `_Face`.
- [ ] **Step 4: Run all checks:** `bash tool/check.sh`; expected: all pass.
- [ ] **Step 5: Commit.**

**Tests that change:** `app/test/playing_card_test.dart` reads the face as one text `Q♠`; it now checks rank and suit.

---

### Task 4: The hand on the table screen

**Files:**
- Create: `app/lib/src/ui/hand_layout.dart` (positions only, no widgets), `app/lib/src/ui/arranged_hand.dart` (the widget)
- Modify: `app/lib/src/ui/table_screen.dart`, `app/lib/src/ui/seat_header.dart`
- Test: `app/test/hand_layout_test.dart`, `app/test/arranged_hand_test.dart`, `app/test/table_screen_test.dart`, `app/test/play_flow_test.dart`

**Interfaces:**
- Consumes: `HandArrangement` (task 2), the new card face (task 3).
- Produces:
  - `HandLayout layoutHand(List<List<Card>> groups, {required double width, required double cardWidth})` with `List<({Card card, int row, double x})> cards` in order and `List<({int group, int row, double x, double width})> labels`, one per group and row it is in.
  - `ArrangedHand`, a widget with `arrangement`, `selected`, `moving`, `cardWidth`, `drawnFrom` (`Rect?`, global: the pile the new card came from), `discardPile` (`Rect?`, global), `onTap(Card)`, `onMove(Card, {required Card beside, required bool after})`, `onDropOnDiscard(Card)`.
  - `SeatHeader(cards: int?)`: that many face-down cards, 28 wide and 10 apart, at the right; the thinking chip takes their place while it shows.

**Layout** (as `layout` in the prototype): up to 6 cards go in one row, more in two. Two rows have at most 7 cards each; among the possible breaks, take the one with the lowest `max(cards in row 1, cards in row 2)`, plus 0 between groups, plus 3 inside a loose group, plus 10 inside a meld; on a tie, the one with more cards in row 1. In a row of `n` cards with `b` group breaks: `gap = clamp((width - cardWidth - (n - 1) * maxStep) / b, 12, 26)` and `step = min(maxStep, (width - cardWidth - gap * b) / (n - 1))`, with `maxStep = cardWidth * 56 / 72`; a new group adds `gap` to the step.

**Card width:** 72 when the safe area is at least 700 dp high, otherwise 56.

**On the table screen:**
- The row above the hand: `Deadwood 26`, followed by ` · best 16` when the first of `ways` is lower, and the button `Sort`, or `Sort · 2 ways` with more than one.
- Under each group a label with a line above it: `Set` or `Run` in green, `Loose` in `AppColors.muted`.
- The fresh card has an amber ring and an amber tag `New`; its semantics label stays the card, with `value: 'New'`.
- A tap selects or deselects a card, also while the opponent thinks. The selection ends when the card leaves the hand, and when you draw.
- Buttons with a card selected: `Move`; in the discard phase also `Discard K♦`, and `Knock` or `Gin` when legal (primary; otherwise Discard is). For the card taken this turn: `Keep it this turn`, disabled, in place of `Discard`.
- After `Move`: the status reads `Tap the card that K♦ should follow.`, the buttons are `Cancel` and `Start a new group`, and tapping a card calls `move(…, after: true)`.
- With no card selected: the draw buttons as today, `Big gin` when legal, else the hint `Tap a card to discard or move it`.
- Dragging: a drop picks the nearest other card, comparing `|dx| + 3 * |dy|` between centres; left half means before, right half after. On the discard pile (its rectangle grown by 24 dp) it discards when that is legal. More than half a card height outside the hand, or an illegal discard: back to its place. No drop ever ends the hand.
- Cards move to a new place in 380 ms (`Curves.easeOutCubic`); a drawn card starts at `drawnFrom`. With `MediaQuery.disableAnimationsOf(context)` everything is at once. A dragged card follows the finger without delay.
- The arrangement starts as `HandArrangement.sorted` for each new hand (`handNo`) and each new controller, and follows the state through `withHand`.
- The opponent's cards move from their own row into `SeatHeader`.

Until task 5, `Knock` plays the plain `Knock(discard)`.

- [ ] **Step 1: Write the failing tests.**
  - `layoutHand`: at width 358 and card width 72, groups of 3, 3 and 5: rows of 6 and 5; every strip is at least 48. Groups of 3, 4 and 4: rows of 7 and 4, no meld split, every strip at least 45. One loose group of 11: rows of 6 and 5. For every hand of 10 or 11 cards from 200 seeds, sorted, at widths 358 and 328: every card lies within the width.
  - `ArrangedHand` and the table screen, at 390×844:
    - after a draw the new card is the rightmost of the last row, marked, and every other card is in the group it was in before;
    - with `Move`, tapping another card puts the card after it; `Start a new group` and `Cancel` work;
    - dragging a card onto the right half of another puts it after it, onto the left half before it; a drop on the middle area puts it back; a drop on the discard pile discards it, but not in the draw phase and not for the card taken this turn;
    - `Sort · 2 ways` switches between the two groupings of a hand that has them, and the deadwood text follows;
    - rearranging works while the opponent thinks; when the opponent moves during a drag, the drop still moves the card;
    - a new hand, or a new controller, while a card is selected: sorted, nothing selected, only cards of the new hand;
    - with animations disabled, a drawn card is in its place after one pump.
  - At 360×640 with text scale 1.3, with 11 cards and one selected: no exception, all 11 cards found, the status not cut off.
- [ ] **Step 2: Run them:** `bash tool/check.sh test app/test/arranged_hand_test.dart`; expected: fail.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run all checks:** `bash tool/check.sh`; expected: all pass.
- [ ] **Step 5: Commit.**

**Tests that change:** `app/test/table_screen_test.dart` (opponent cards 28 wide and 10 apart; button texts `Knock` and `Gin`; hint and status texts) and `app/test/play_flow_test.dart` (button text `Knock`).

---

### Task 5: The knock sheet

**Files:**
- Create: `app/lib/src/ui/knock_sheet.dart`
- Modify: `app/lib/src/ui/table_screen.dart`
- Test: `app/test/knock_sheet_test.dart`, `app/test/table_screen_test.dart`, `app/test/play_flow_test.dart`

**Interfaces:**
- Consumes: `meldChoices`, `Knock(discard, melds: …)` (task 1), the table screen (task 4).
- Produces:
  - `List<Card> cardsToAdd(List<List<Card>> melds, Set<Card> seen)`: the cards not in `seen` that extend one of `melds`, by rank, then suit.
  - `Future<MeldResult?> showKnockSheet(BuildContext context, {required List<MeldResult> choices, required List<List<Card>> onTable, required Set<Card> seen})`: null when closed without choosing.

On the table screen, `Knock` takes `meldChoices` of the hand without the discard, keeping those with 10 points or less. With one, it plays `Knock(discard)`. With more, it opens the sheet and plays `Knock(discard, melds: chosen.melds)`, also for the first choice. `Gin` and `Big gin` never open it. `seen` is your hand and the discard pile; the opponent's hand is never read.

The sheet, as in the prototype: the title `Which melds do you lay down?`; per choice a button with `Lowest deadwood` (the first) or `Another way`, plus ` · your table now` when its melds are those on your table without the discard; `Deadwood 9`; its melds as small cards; `Your opponent could add: A♥, 5♥`, or `nothing`. The first is selected at the start. Below: `Back` and `Knock with 9`. The choices scroll when they do not fit; the two buttons stay visible.

- [ ] **Step 1: Write the failing tests:**
  - `cardsToAdd`, hand A: for the 4s and the diamonds `4♦ 6♦ J♦`; for the hearts and the diamonds `A♥ 5♥ 6♦ J♦`; with `J♦` in `seen` it is left out.
  - On the table, in a position with two ways to knock (search Greedy self-play as `_knockPosition` does): `Knock` opens the sheet with the first choice selected; choosing the second and confirming ends the hand with those `knockerMelds`; replaying the saved actions gives the same result and scores.
  - With one way: `Knock` ends the hand without a sheet. With gin: no sheet.
  - `Back` and the system back button close the sheet and leave the state and your arrangement as they were. Two fast taps on `Knock with …` knock once, with no exception.
  - At 360×640 with text scale 1.3: no exception, both buttons visible.
- [ ] **Step 2: Run them:** `bash tool/check.sh test app/test/knock_sheet_test.dart`; expected: fail.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run all checks:** `bash tool/check.sh`; expected: all pass.
- [ ] **Step 5: Commit.**

**Tests that change:** `app/test/play_flow_test.dart` and `app/test/table_screen_test.dart` confirm the sheet when it appears after `Knock`.

---

## After the five tasks (by hand)

- Regenerate the screenshots: `SCREENSHOTS=1 bash tool/check.sh test app/test/screenshots_test.dart`.
- Play a few games on the S24 Ultra: dragging, the new card, sorting, a knock with a choice.
