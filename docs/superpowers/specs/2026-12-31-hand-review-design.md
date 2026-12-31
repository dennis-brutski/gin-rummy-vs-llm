# Review after a hand: design

Date: 2026-12-31. Status: approved by the owner on 2026-12-31. Plan: `docs/superpowers/plans/2026-12-31-hand-review.md`.

## Why

After a lost hand a player asks: was it the cards, or did I play badly? The app has a strong bot on the phone that can answer. It is the main feature of version 0.2.0, for players who already know gin rummy. It also answers the usual complaint about gin apps, that the computer cheats: the player sees how much the cards decided.

## Goals

1. After each hand, the player sees how much the cards and how much their own moves changed their chance to win the game.
2. The player sees which moves cost the most and what was better, and can open the replay at that move.
3. After the game, the player sees all hands together and one habit that costs them games.
4. Nothing slows the game down: the review never makes the bot or the player wait.

## Not goals

- Lessons, rules for beginners, or a written reason why a move is better.
- Reviewing the opponent's moves, or a match the player only watched.
- A new network or stronger bots.
- Hints before the player moves: the overlays do that already.

## Must not happen

- A move judged by cards the player could not see.
- A small or uncertain difference shown as a mistake.
- Lost games, or a finished game that cannot be opened because its review is missing or damaged.
- Anything sent off the phone.

## What the trial showed

A throwaway program reviewed 285 hands of the owner's games with many playouts (the thorough check), then again with few.

| With few playouts | |
|---|---|
| Moves that cost 3 points or more, found | 75 of 86 |
| Moves shown (2 points or more) | 131, about one in every second hand |
| Shown, but not confirmed by the thorough check | 11 (8%) |
| Effect of the cards, usual distance from the thorough check | about 3 points; more than 10 points off in 5 of 90 hands |
| Time per hand, estimated for one PC core with the app's Dart code | about 5 s |

"Points" are percentage points of the chance to win the game.

- The moves found by the thorough check cost 3.1 points on average. Played out with the opponent's real cards it was 3.0 ± 1.0, so the review is right on average; one verdict can still be wrong. The evidence is good for knocks and weaker for "you threw the wrong card".
- The Level 2 network was clearly worse, so the review uses Level 3's.
- Limits: the games of one player, the settings were chosen on the same games, and no phone was timed.

## Approaches

| | Trade-off |
|---|---|
| **A. In the background after each hand** *(chosen)* | The review is there when the player is curious. It needs care so that it never slows the bot. |
| B. Only on request | No work for nothing, but the player waits each time and many never find it. |
| C. While the player thinks, during the hand | Ready at once, but the processor and the battery work all the time. |

If the phone is too slow for A, we fall back to B (see "Order of work").

## The screens

The owner has seen them drawn in the app's look.

### Hand result

Below both hands comes a panel, above the list of the model's moves if there is one:

```
 Review            Chance to win 50% → 28%
 The cards              |                even
 Your moves     ########|                −23%
 ------------------------------------------
 Move 18
 You threw 7♦ −12%                  [ Show ]
 Better: knock with K♦
 ------------------------------------------
 2 more moves                      −10%  v
 ------------------------------------------
 Cards left in the stock             22  v
```

- The most expensive move is open; the others unfold. "Show" opens the replay at that move.
- A value below 3 points reads "even".
- **The rest:** the cards and the moves do not always add up to the whole change. What is left is the opponent's play and the inaccuracy of the estimates. From 5 points on it gets its own line, "The rest".
- No costly move: "No costly move found". If the hand was lost and the cards cost 5 points or more, also "You lost this hand to the cards."
- Not ready yet: "Checking your moves…" with a progress bar. "Next hand" always works.
- The cards left in the stock need no review, so they show at once, in the order they would have been drawn.
- Held sideways, the panel goes below the two hands, as the model's moves do today.

### Replay

At a costly move the middle panel shows the move played and the better one, each with its chance to win, and "Judged from what you could see then, not from the bot's cards." The played card is marked "You threw", the better one "Better". Two more buttons jump to the previous and next costly move; they are missing when the game has none.

### After the game

The last hand's result offers "Review of the game". It shows the sums for the cards, the moves and the rest, a row per hand (result, chance to win before and after, cost of the moves) that opens the hand, and the habit line. The same screen opens from the game's row in Results, beside the replay.

### The habit line

"You often knock too late: 22 times in your last 20 games. It cost you about 5% per game." Or the same for "too early". It appears after at least 10 reviewed games, when one of the two happened at least 8 times in the last 20 and at least 3 times as often as the other. No other habits in this version: the trial is only clear about knocks.

Hands in which a bot's moves were shown do not count here, because then the player may have followed the tip. For games from 0.1.0, and when the app was closed before the review, nobody knows; those hands count.

### Settings

- The section "Debug" becomes "Coach". Its switches stay as they are and keep their values.
- The three switches are independent. The opponent's guess has nothing to do with the review. "Show a bot's moves" answers "what should I play now?" and the review "what did it cost me?".
- The two can disagree when the player picked Level 2 for the moves. Its row then says: "Answers faster. The review uses Level 3 and may disagree".
- A new switch there, "Review after each hand", is on by default. Off, no review is worked out, and the stock still shows.

## How it works

### Judging a move

For each of the player's decisions with more than one legal move, except a gin that was taken:

1. Compare the moves Level 3 would compare, always with the one the player made, on 60 imagined deals. The deals come from the dealing network and only from what the player had seen.
2. If another move was better, play both out again on 300 **new** deals. New ones, because the winner of the first round was partly just lucky there.
3. Show it if it costs at least 2 points and more than 2 standard errors.

All in chances to win the game, from the score and the dealer, as Level 3 counts them. Big gin counts as gin.

### The cards

For the deal and each card drawn from the stock by either player: how much better was the real card than an average one? Both are played out 128 times with the network in both seats. This part uses all cards, because it measures luck and judges nobody.

### Parts

| Part | Where | Job |
|---|---|---|
| Hand review | `engine/` | From a game's seed and actions and a hand number to the review of that hand. Pure Dart, no Flutter. The same input always gives the same review. |
| Reviewer | `app/lib/src/game/` | A queue of hands to review, in background isolates. It stops while a bot or a language model thinks, or the overlays do, and goes on afterwards. |
| Review store | `app/lib/src/game/` | One line per hand in `reviews.jsonl`, beside the finished games, with whether a bot's moves were shown. |
| Review panel, game review | `app/lib/src/ui/` | The screens above. |

- A review is found by the game's seed and the hand's number, and carries the version of the method. A missing, damaged or outdated one is worked out again when the player opens the game in Results. That also covers games from 0.1.0 and an app that was closed too early.
- `finished_games.jsonl` and `current_game.json` do not change.
- The review only needs networks that the app already has.

## Tests

- **Judging:** hands where the better move is certain, such as a free knock with a sure win of the game; the played move is always compared; a gin that was taken is never judged.
- **No peeking:** other hidden cards with the same view give the same verdict on a move.
- **Luck:** an average card gives about 0; swapping the seats swaps the sign.
- **Reviewer:** it stops while a bot thinks and goes on afterwards; "Next hand" during a review; leaving the game.
- **Store:** a damaged line, an old version, a game without reviews.
- **Screens:** each state, sideways, large text, screen reader labels.
- **Quality, once, on the owner's PC:** the app's review on the same 285 hands finds at least 70 of the 86 expensive moves, and at most 12% of the moves shown are not confirmed by the thorough check.

## Order of work

1. The hand review in `engine/`, with the quality check.
2. A time test on the owner's phone, before any screen is built. **If half of the hands take longer than 20 seconds, the review only starts on request (approach B).**
3. The reviewer, the store and the panel after a hand, with the stock.
4. The replay marks, the review of the game, the habit line and the settings.
5. The owner plays some games with it, then release 0.2.0.

## Calls made here, for the owner to check

- The numbers: 2 points to show a move, 3 for "even", 5 for "The rest", and those of the habit line.
- Old games are reviewed when they are opened, not all at once.
- The name "Coach", and the switch for the review.

## Left to the builder

File and class names, how the work is split between isolates, animations, and the exact wording for a screen reader.
