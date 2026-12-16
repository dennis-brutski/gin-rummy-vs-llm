# Proposal: the trained model says why it plays a move

Status: proposal, not planned. Written 2026-12-16 after a brainstorm with the owner.
Comes after the current plan (the 200,000-position run, the own-games round).

## Why

Reasons are the main reason to play against a language model (Qwen3.5 0.8B) and not a
small dedicated network. In score mode, a tiny network would likely play just as well
(Kelidari et al. 2026; searchless chess, Ruoss et al. 2024), at under 1 MB instead of
about 510 MB. Only reasons, chat or personality make the language model worth its size.

Today the trained models play without reasons. Score mode reads letter probabilities
and writes no text. A 2-game test of c100k in `json_reason` mode gave reasons that made
no sense, and it lost both games (2.7 s per decision on the GPU, 101 of 170 moves fallbacks).
The model was never trained to give reasons.

## What a reason has to be

The owner decided: **true facts that fit the move are enough.** The reason need not be
the actual cause of the model's choice. No language model's stated reason proves that.
So the reason may come after the move. Then the move is chosen exactly as today, and
playing strength does not change.

Example of the goal: "They took the 10♣, so I keep the 9♣ and drop the K♠."

## Where the reasons come from: the Teacher's facts

The Teacher (`engine/lib/src/bots/teacher_player.dart`) and its helpers already compute
the facts a reason needs:

| Fact | Source | Example wording |
|---|---|---|
| Cards the opponent surely holds | `knownOpponentCards` (`known_cards.dart`) | "They took the 10♣." |
| How likely a card helps the opponent | `imagineHand` (`opponent_reading.dart`): 60 weighted guesses of the opponent's hand | "The 9♣ would likely help them." |
| Own melds and deadwood after the move | `melds.dart` | "Keeps my 7-8-9♥, deadwood 12." |
| Cards that would complete a meld | `melds.dart` | "Two cards make the run." |
| How much better the move is | Teacher values over 160 deals | "About 2 points better than dropping the Q." |
| Knock decision | the Maravich knock rule (`careful_rules.dart`) | "Deadwood 6 this early, so I knock." |

The reason for a labelled position is built from the fact that best separates the chosen
move from the second-best: a safer discard, a lower deadwood, a kept meld chance or a
knock. Each fact is worded by a fixed template, with a few wordings per kind so the text
does not get monotonous. The reasons are computed, so every fact in a label is true.

## Approaches considered

**A. Qwen learns to say the reason (preferred).**
- **Training:** the training answer becomes the letter followed by one short sentence:
  `C They took the 10♣; I keep the 9♣ and drop the K♠.`
- **Playing:**
  - The move is still picked from the letter probabilities, as in score mode.
  - Only after that, and only while "Show reasoning live" is on, the model writes the sentence after the chosen letter.
  - With the toggle off, nothing gets slower.
- **Safety net:** the app checks the sentence against the position. Every card it names
  must really be where the sentence says: in the model's hand, taken by the opponent, or
  in the discard pile. If a check fails, no reason is shown.
- **Pros:** the reason comes from the model the player plays against.
- **Cons:**
  - Needs retraining with longer answers.
  - Adds about 1 s per move with reasons on (estimate, not measured).
  - A 0.8B model may not learn good reasons; only a test shows that.

**B. The engine writes the reason, and Qwen only plays.**
- The app computes the same facts for the move the model picked and fills in a template.
  Always correct, and no extra time.
- **Cons:** Qwen says nothing itself, so the language model is no longer needed. That
  reopens the question of a tiny network.

**C. Reason before the move, so the move depends on it.** Dropped. Training rationales
before the answer made decisions clearly worse for a LoRA model (NVIDIA, Ashkboos et al.
2026, arXiv 2611.17072: argmax accuracy about 83% → 70–74%). It is also slower, and the
owner does not need the reason to be the cause.

What the sources say (from NotebookLM, not yet checked against the papers):
- Short computed reasons work better for small models than long reasons written by an LLM.
- A reason after the answer keeps answer accuracy, but it is a justification added afterwards.

## First step if approach A is taken: a small test

Before any app work:
1. Write reasons for the existing 100k labelled positions, with a new engine tool next to `label.dart`.
2. Train one model on letter plus reason. Keep the loss on the letter as today (the
   cautious softmax target over all letters), and add the loss on the reason tokens.
3. Measure on the 2,000 choosing positions:
   - Value lost stays at about c100k's 1.03, or not more than 5% worse.
   - Share of reasons that pass the fact check: aim for 95% or more.
   - Tokens per reason and seconds per reason on the GPU.
4. The owner reads about 30 reasons and judges whether they sound right.

Only if the test passes: the app part. That means a new answer mode (score plus reason),
the fact check, and showing the reason under "Show reasoning live".

## Open points

- How to word reasons for draw decisions (taking the upcard or drawing from the stock).
  These have fewer facts than discards.
- Whether the reason should name the second-best move ("instead of the Q").
- English only for now; other languages would need templates per language.
- How the phone's speed with reasons on feels in real play; it has to be measured.

## Related

- Issue #160: ideas for the Teacher (game-score values, stronger playouts, RL after imitation).
- Issue #163 / PR #166: the app says when a model plays without reasons.
- `docs/training/2026-12-comparison-runs.md`: c100k results (1.03 value lost, 64.5% against Greedy).
