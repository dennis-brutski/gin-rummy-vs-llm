# Review after a hand: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** After each hand the app says how much the cards and how much the player's own moves changed the chance to win, and which moves cost the most.

**Architecture:** `engine/` turns a finished hand into small independent tasks (judge one move, measure one card) and their answers into a `HandReview`. The app's `HandReviewer` runs the tasks in background isolates, a few at a time, and stops between them while a bot thinks. Reviews are kept in `reviews.jsonl` and shown on the hand result, in the replay and in a review of the game.

**Tech Stack:** Dart (`engine/`), Flutter (`app/`). No new package.

**Spec:** `docs/superpowers/specs/2026-12-31-hand-review-design.md`

Task 1 is a factory issue. Task 2 needs the owner's games and phone, so it is done by hand; **it decides whether tasks 3 to 5 are built as written.** Tasks 3 and 4 are one factory issue, task 5 another. Task 6 is the release.

## Global Constraints

- A move is judged only from the player's `PlayerView`. The opponent's hand and the order of the stock are used only for the effect of the cards.
- Numbers: 60 deals first, 300 new deals for the second look, 128 playouts per card. A move is costly from 0.02 of win chance and more than 2 standard errors. "even" below 0.03, "The rest" from 0.05.
- Chances are 0 to 1 in code, whole percent on screen, with `−` (U+2212) and `+`. They come from `WinChances.neural`.
- Networks: `net1024-r4` for the moves and `hand-deal` for the deals, as Level 3 (`NetSearchPlayer.mega`).
- The same hand always gets the same review, on any number of isolates.
- `finished_games.jsonl` and `current_game.json` keep their format. A missing or damaged `reviews.jsonl` never stops a game or Results.
- Nothing leaves the phone. No new permission, no new Dart package.
- Every screen works in portrait and sideways, with large text and a screen reader, as the screens around it do.

## Review Focus

1. The player knocked with chosen melds (`knock, discarding K♦, melding …`): it is the same move as the plain knock, so it is never "better: knock" (Task 1).
2. The app is closed during a review: the game is unharmed, and the hand is reviewed when the game is opened in Results (Task 3).
3. The player taps "Next hand" at once and the bot starts to think: the review waits, and the bot is not slower (Task 3).
4. The reviewing isolate fails or its networks cannot be read: the panel goes away, the hand result and "Next hand" still work (Tasks 3 and 4).
5. A game against a language model, a drawn hand and a hand of a game that is not finished: all have a review (Tasks 1 and 4).

---

### Task 1: The review of a hand (factory issue)

**Files:**
- Create: `engine/lib/src/hand_review.dart`
- Modify: `engine/lib/gin_engine.dart` (export it, and `Workers` beside `endWith`)
- Test: `engine/test/hand_review_test.dart`

**Interfaces:**
- Consumes: `NetSearchPlayer.mega(...).compared(view, legal)`, `ViewDealer`, `FastHand.of(...)`, `.copy()`, `.playOut(netMoves(net), seat)`, `winStepsAfter(points, view, WinChances.neural)`, `errorOfDifference`, `netActionIndex`, `actionFromId`, `newGame`, `nextHand`, `apply`, `viewFor`, `legalActions`.
- Produces:

```dart
/// Goes up when the same hand would get another review.
const handReviewVersion = 1;

/// A move of the reviewed player that cost at least 0.02. [move] is its place
/// among all moves of the hand, from 0. The chances are to win the game.
typedef CostlyMove = ({int move, Action played, Action better, double chancePlayed, double chanceBetter});

/// A part of the work that needs no other part. It can be sent to an isolate.
sealed class ReviewTask {}

/// What a task found: a costly move or none, and the luck of a card for the
/// reviewed player (0 for a judged move).
typedef ReviewAnswer = ({CostlyMove? costly, double luck});

final class ReviewPlayouts {
  ReviewPlayouts({required NetWeights net, required NetWeights dealing});
  ReviewAnswer answer(ReviewTask task);
}

final class HandToReview {
  /// Hand [handNo] (from 1) of a game, for the player at [seat]. Throws an
  /// [ArgumentError] if the actions do not replay or that hand is not over.
  factory HandToReview.fromGame(int seed, List<String> actions, {required int handNo, required int seat});
  List<ReviewTask> get tasks;
}

final class HandReview {
  /// [answers] in the order of [HandToReview.tasks].
  factory HandReview.of(HandToReview hand, List<ReviewAnswer> answers);
  /// Throws a [FormatException] for anything but a review of this version.
  factory HandReview.fromJson(Map<String, Object?> json);
  Map<String, Object?> toJson();
  double get before;  // chance to win the game before the deal
  double get after;   // and after the hand; 1 or 0 if it ended the game
  double get cards;   // the luck of the deal and of both players' draws
  List<CostlyMove> get costly;  // the dearest first
  double get moves;   // minus the sum of what they cost, so 0 or less
  double get rest;    // after - before - cards - moves
}
```

**How a move is judged** (one task for each of the player's moves with more than one legal move, except a `Gin` or `BigGin` that was made):

1. Leave `BigGin` out of the legal moves. The candidates are the legal gin alone if there is one, else `compared(...)`; the played move is always added, unless a candidate has the same `netActionIndex`.
2. Play all out on the same 60 deals of a `ViewDealer`. If the played move has the best average, there is no costly move.
3. Play the best one and the played one out on 300 deals of a `ViewDealer` **with another seed**. Their averages are the two chances. It is costly if the difference is at least 0.02 and more than 2 × `errorOfDifference`.

**How a card is measured** (one task for the deal, one for each `DrawStock` of either player): the chance of the reviewed player with the real card minus that with an average one, all hands open, the network in both seats.

- *Draw:* 128 times, shuffle the stock below the drawn card. Play it out as it is, and once more with the drawn card and another card of the stock swapped; take these other cards in turn from a shuffled stock. The luck is the average difference × (n − 1) / n for a stock of n cards.
- *Deal:* the average over 128 orders of the stock with the real hands and upcard, minus the average over 256 whole new deals, one playout each. The first move is the network's.

Every task has a seed of its own from the game's seed, the hand's number and the task's place.

- [ ] **Step 1: Write the failing tests** in `engine/test/hand_review_test.dart`, with the small networks of `test/look_ahead/nets.dart`:

```dart
test('a knock that surely wins the game is better than going on')       // 95 points, 9 deadwood, opponent's hand full of loose cards: one costly move, better is Knock, chanceBetter > chancePlayed
test('a knock with chosen melds is the same move as the plain knock')   // no costly move with better: Knock of the same discard
test('a gin that was made is not judged, a gin passed up is')
test('a verdict does not depend on what the player could not see')      // two games states with the same view, other hidden cards: equal ReviewAnswer
test('the luck of all cards of a stock adds up to about nothing')       // each card of a short stock once as the drawn one: |average| < 0.03
test('the luck of one player is the bad luck of the other')             // same hand, seat 0 and 1: cards == -cards within 0.03
test('the parts add up to the whole change')                            // before + cards + moves + rest == after, within 1e-9
test('the same hand gives the same review, also with the tasks answered in another order')
test('a drawn hand has a review, and the hand that ends the game ends at 1 or 0')
test('an unfinished hand and an illegal move are refused')              // ArgumentError
test('a review survives JSON; another version is refused')              // FormatException
```

- [ ] **Step 2: Run them.** `cd engine && dart test test/hand_review_test.dart`. Expected: FAIL, `HandToReview` is not defined.
- [ ] **Step 3: Implement** `engine/lib/src/hand_review.dart` and the exports.
- [ ] **Step 4: Run them again.** Expected: PASS, in less than 30 seconds.
- [ ] **Step 5: Run `bash tool/check.sh` and commit.**

### Task 2: Is it good and fast enough? (by hand, with the owner)

**Files:** none in the repo. Throwaway programs in `train/phone/review/` (git-ignored) and an app of its own, "Gin TRIAL", beside the real one.

**Interfaces:** Consumes Task 1's `HandToReview`, `ReviewPlayouts`, `HandReview`.

- [ ] **Step 1: Quality.** Review the owner's 285 hands with the engine's code and compare with `thorough.jsonl` as `compare.py` does. Expected: at least 70 of the 86 moves that cost 3 points or more are found, and at most 12% of the moves shown are not confirmed.
- [ ] **Step 2: Time on the phone.** A trial app reviews 20 of these hands on all cores but two and shows the median and the longest time. The owner installs and runs it. Expected: a median of at most 20 seconds.
- [ ] **Step 3: Decide.** Good and fast: close the issue; tasks 3 to 5 go ahead. Too slow: first change tasks 3 and 4 so that a review starts only when the player taps "Review this hand". Not good: stop and tell the owner.

### Task 3: Reviews in the background (factory issue, with task 4)

**Files:**
- Create: `app/lib/src/game/review_store.dart`, `app/lib/src/game/hand_reviewer.dart`
- Modify: `app/lib/src/game/game_controller.dart` (`SavedGame get saved`), `app/lib/src/app_session.dart`, `app/lib/main.dart`, `app/lib/src/settings.dart`, `app/lib/src/ui/table_screen.dart`, `app/lib/src/ui/home_screen.dart`
- Test: `app/test/review_store_test.dart`, `app/test/hand_reviewer_test.dart` (new), `app/test/home_test.dart`

**Interfaces:**
- Consumes: Task 1; `NetAsset.net1024`, `NetAsset.handDeal` (`bytes()`); `searchCores`; `GameController.thinkingSeat`; `TableInsights.lookingAhead`.
- Produces:

```dart
typedef StoredReview = ({int seed, int handNo, bool tips, HandReview review});

abstract interface class ReviewStore {       // FileReviewStore(Directory), MemoryReviewStore()
  Future<List<StoredReview>> load();         // skips damaged lines and other versions; the last line of a hand counts
  Future<void> add(StoredReview r);          // appends to reviews.jsonl
}

/// Answers tasks away from the screen's isolate; null once it was closed.
abstract interface class ReviewRun {
  Future<List<ReviewAnswer>> answers(List<ReviewTask> tasks);
  Future<void> close();
}

class HandReviewer extends ChangeNotifier {
  HandReviewer({required ReviewStore store, required ReviewRun Function() newRun, required int batch});
  void add(SavedGame game, {required int handNo, bool tips = false});  // ignored if reviewed or waiting, or without a human
  void addGame(SavedGame game);              // every finished hand that has no review
  HandReview? reviewOf(int seed, int handNo);
  bool tipsShown(int seed, int handNo);
  double? progressOf(int seed, int handNo);  // 0 to 1; null when it is not waiting
  void hold(Object by);                      // no new tasks until every holder let go
  void release(Object by);
}
```

**Rules:**
- The newest hand first. `batch` tasks are asked at a time (`searchCores(...)` in the app); held, the next batch waits. Finished answers of a held hand are kept.
- The networks are read in the background isolates, not on the screen's. The isolates end when nothing waits.
- A hand whose tasks fail is dropped with a `debugPrint`: no review and no progress; the next hand goes on.
- `AppSession` owns the reviewer. It adds each hand of a game with a human when it ends, if `Settings.reviewHands` is on, and holds it while `thinkingSeat` is not null and is the opponent's, and while a model loads. The table holds it while `lookingAhead`.
- `tips` is true if `Settings.showNeuralMoves` was on at any of the player's moves of the hand.
- `Settings.reviewHands`: default true, `'review_hands'` in the file.
- Settings sheet: the heading "Debug" becomes "Coach". First in it: "Review after each hand", "How much the cards and your moves changed your chance to win". The Level 2 row says "Answers faster. The review uses Level 3 and may disagree".

- [ ] **Step 1: Write the failing tests**, with a `ReviewRun` that the test controls:

```dart
// review_store_test.dart
test('a review comes back after a restart'); test('a damaged line and another version are skipped');
// hand_reviewer_test.dart
test('a hand is reviewed, stored and told to listeners');
test('held, it asks for nothing new and keeps the answers it has');
test('it goes on only when every holder has let go');
test('the newest hand comes first');
test('a hand that fails has no review, and the next one goes on');
test('a match without a human and a hand already reviewed are ignored');
test('addGame reviews only the hands that have none');
// home_test.dart
testWidgets('the settings sheet has a Coach section with the review switch, on');
testWidgets('the Level 2 row says that the review may disagree');
```

- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them, then `bash tool/check.sh`.** Expected: PASS. **Commit.**

### Task 4: The review on the hand result (same factory issue)

**Files:**
- Create: `app/lib/src/ui/review_panel.dart`
- Modify: `app/lib/src/ui/hand_result_screen.dart`, `app/lib/src/ui/replay_screen.dart` (`ReplayScreen(startAt:)`, the index of the step to open), `app/lib/main.dart`
- Test: `app/test/review_panel_test.dart` (new), `app/test/hand_result_test.dart`

**Interfaces:**
- Consumes: `HandReviewer`.
- Produces: `ReviewPanel({HandReview? review, double? progress, required bool lost, required ValueChanged<CostlyMove> onShow})`, `ReviewBars({required double cards, required double moves, required double rest})`, `String changeText(double change)` (`even`, `−23%`, `+6%`).

**What it shows:** below both hands and above the model's moves; sideways, below the two hands.

- Heading "Review", beside it "Chance to win 50% → 28%". A bar each for "The cards" (`AppColors.muted`) and "Your moves" (`AppColors.amber`), to the left of a middle line for a loss and to the right for a gain; "The rest" only from 0.05.
- The dearest move: "Move 18" (its place in the hand, from 1), "You threw 7♦ −12%", "Better: knock with K♦", button "Show". Other wordings: "You drew from the stock", "You took 2♣", "You passed", "You knocked with K♦"; "Better: throw 7♣", "Better: take 2♣", "Better: draw from the stock", "Better: pass", "Better: go gin".
- "2 more moves −10%" (or "1 more move") unfolds the others.
- Without a costly move: "No costly move found"; if the hand was lost and the cards cost 0.05 or more, also "You lost this hand to the cards."
- With only a `progress`: "Checking your moves…" and the bar. With neither: no panel.
- "Cards left in the stock 22" unfolds the cards, the next one to be drawn first. It does not need a review; a match that is watched has it too.
- "Show" opens the replay of the game so far, just before that move.

- [ ] **Step 1: Write the failing tests:** each line above is one `testWidgets`; also: "Next hand" works during a review; sideways and at text scale 2 nothing overflows; the bars have one screen reader label with the numbers.
- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them, then `bash tool/check.sh`.** Expected: PASS. **Commit.**

### Task 5: The replay, the review of the game and the habit line (factory issue)

**Files:**
- Create: `app/lib/src/game/knock_habit.dart`, `app/lib/src/ui/game_review_screen.dart`
- Modify: `app/lib/src/ui/replay_screen.dart`, `app/lib/src/ui/replay_panel.dart`, `app/lib/src/ui/replay_hand.dart`, `app/lib/src/ui/hand_result_screen.dart`, `app/lib/src/ui/results_screen.dart`, `app/lib/main.dart`
- Test: `app/test/knock_habit_test.dart`, `app/test/game_review_test.dart` (new), `app/test/results_screen_test.dart`, `app/test/hand_result_test.dart`

**Interfaces:**
- Consumes: `HandReviewer`, `ReviewBars`, `changeText`, `ReplayScreen(startAt:)`.
- Produces:

```dart
enum KnockTiming { late, early }

/// The habit in the last 20 of [games], each the reviews of one finished game,
/// oldest first; null when it is not clear.
({KnockTiming timing, int times, int games, double perGame})? knockHabit(List<List<StoredReview>> games);
```

**Rules:**
- *Late* is a costly `Discard` with a better `Knock`; *early* a costly `Knock` with a better `Discard`. Hands with `tips` do not count. A game counts if at least one of its hands does. There is a habit from 10 games on, if one of the two happened at least 8 times and at least 3 times as often as the other. `perGame` is the cost of these moves divided by the games.
- *Replay:* the step to stop at is the position before the costly move. There the panel shows, above the move: "You threw 7♦ · 52% to win", "Better: knock with K♦ · 64% to win" and "Judged from what you could see then, not from the bot's cards." The played card is tagged "You threw", the better one "Better", as `New` is today. Two buttons, "Previous costly move" and "Next costly move", only in a game that has one.
- *Review of the game:* who won with the final scores; "What decided it" with the sums as `ReviewBars`; a row per hand ("Hand 1", "Bot won 45", "50% → 28%", "−23%" or "–") that opens the replay at the hand's dearest move, or else at its start; the habit: "You often knock too late" or "You often knock too early", "22 times in your last 20 games. It cost you about 5% per game."
- It opens from the last hand's result ("Review of the game", above "Home") and from a button of its own in the game's row in Results, for games with a human. Opening it calls `addGame`; hands without a review yet show their progress, and the sums say "3 of 5 hands checked".

- [ ] **Step 1: Write the failing tests:**

```dart
// knock_habit_test.dart
test('8 late knocks in 10 games are a habit, 7 are not'); test('9 games are too few');
test('late and early about as often is no habit'); test('hands with tips do not count');
test('only the last 20 games count');
// game_review_test.dart
testWidgets('the sums and a row per hand'); testWidgets('hands still being checked');
testWidgets('a hand opens the replay at its dearest move');
testWidgets('the replay marks the played and the better card');
testWidgets('the buttons go to the next and the previous costly move');
testWidgets('a game without a costly move has no such buttons');
testWidgets('sideways and with large text nothing overflows');
// results_screen_test.dart
testWidgets('a game with a human opens its review; a match has no such button');
```

- [ ] **Step 2: Run them.** Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them, then `bash tool/check.sh`.** Expected: PASS. **Commit.**

### Task 6: Release 0.2.0 (by hand, with the owner)

- [ ] The owner plays some games with the new app on the phone, with and without the bot's moves shown.
- [ ] New README screenshots (`app/test/screenshots_test.dart`), a line about the review in the README, version `0.2.0+2`.
- [ ] Release as in `docs/releasing.md`.
