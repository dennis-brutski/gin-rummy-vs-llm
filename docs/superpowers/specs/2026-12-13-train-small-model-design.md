# Training a small model to play gin rummy: Design

Date: 2026-12-13 · Status: approved by the owner, with Qwen3.5 0.8B as the first model

Replaces the section "Training (next project, after v1)" of `2026-12-10-gin-rummy-vs-llm-design.md`. The rules, the app and the engine bots stay as described there and in issues #64 and #65.

## Intent

The app's opponent is a language model on the phone. Untrained, small models play badly at every size we tried, and bigger was not clearly better. This project trains Qwen3.5 0.8B on the Teacher bot's judgement, so that a small and fast model becomes an opponent worth playing. It is also the project's main experiment: how much gin can a very small LLM learn?

## Goals

1. A trained Qwen3.5 0.8B that **beats Greedy** over whole games: the lower end of the 95% interval of its win rate is above 50%.
2. Stretch goal: the same against Careful.
3. Quick turns: on the S24 Ultra, at most about 1 s per move in letter mode. In the spike, Qwen3 0.6B took 0.47 s (median) and Qwen3 1.7B 1.1 s; Qwen3.5 0.8B has not been measured. Slower than that is the owner's decision.
4. It can be chosen in the app like any other model.
5. Every result can be repeated: seeds, data files, settings and prompt version are recorded with it.

## Non-goals

- **Explaining moves.** The first version is silent. Step two, later, is "move, then reason": the model picks its move as it does here, then explains it. Nothing here may block that.
- Online reinforcement learning, general chat ability, iPhone.
- Other base models in the first run. Qwen3 0.6B and Qwen3 1.7B can follow later with the same labelled positions.

## Anti-goals (a failure even if the numbers look good)

- Winning through Greedy's help: a game in which a fallback move was played does not count as the model's.
- A model that only beats Greedy. Greedy is easy to exploit, so results against Careful and Patient are always reported too.
- Choosing a model on the same positions or games that the final result is reported on.

## Before this can start

- **#64 and #65 are merged and the Teacher passes its mark** (above 50% against Greedy, Careful and Patient at the lower end of the interval). 500 games each are enough when the interval leaves out 50%; otherwise up to 2,000. Passed: see `docs/training/2026-12-teacher-check.md`.
- **Train on cautious values.** The Teacher plays its base move unless another is clearly better, but the model learns from the values of all moves. A player that simply takes the highest value could be much weaker than the Teacher: in an early trial, 10 deals per decision and playing the best average won only 15% against Greedy. So the model learns **cautious values**: each move's value is lowered by 2 × its standard error from `std_errors`. The base move has no such error, so it keeps its value. This copies the caution of the Teacher that passed the check. Raw values are tried only if the trained model falls short; `teacher:160:0` (margin 0) is not run beforehand, because the difference to the Teacher is likely smaller than 2,000 games can show.

The prompt (step 1) does not depend on the Teacher and can be built earlier.

## Approaches considered

| Option | Trade-off |
|---|---|
| **A. Learn from the values of all moves, answer with a letter** *(chosen by the owner)* | Near-ties count as near-ties and blunders as blunders. One training stage, and the fastest answer mode. Needs a small loss of our own, and no source tested this on a small LLM playing gin. |
| B. Learn the best move as JSON, then train on preferences | Standard tools, closest to the published card-game and poker work. Two stages, slower answers, and the first stage treats a near-tie like a blunder. |
| A small non-LLM network | Fastest, but can never explain a move and is not the LLM opponent this app is about. Dropped. |

**Evidence for A:** in "Amortized Planning" (chess, arXiv 2402.04494), copying only the best move was clearly weaker than learning values, even with the same number of examples (0 against +252 and +264 relative Elo). The authors suspect that training on the teacher's full distribution over moves would close most of that gap, but did not test it. That is why step 3 compares both targets before the full run.

## How it works

```
engine (Dart)            gin_llm (Dart)          train/ (Python)            llama.cpp
positions + Teacher  →   prompt v2, letters  →   Qwen3.5 0.8B + LoRA    →   GGUF  →  match.dart, app
values                   one line each           loss on the letters
      ↑                                                                        │
      └────────────── positions the model reached in its own games ────────────┘
```

**The prompt is written only in Dart.** Python receives finished text and never builds a prompt, so training and play cannot drift apart.

### 1. Prompt v2 and the untrained baseline

`buildPrompt` in `gin_llm` gains two facts, for every model:

- all discards of this hand, oldest first, instead of only the top card;
- the cards the opponent took and still holds (`knownOpponentCards`).

Both are things an attentive player at the table knows. There are still **no hints** about melds, deadwood or whether a knock is wise. `promptVersion` becomes `v2` and v1 is removed: nobody plays yet, so there is no need to keep it.

Then untrained Qwen3.5 0.8B in letter mode is measured with v2. That baseline is the first result.

**The trained model gets a short prompt without the rules text.** llama.cpp can't reuse the start of a prompt with Qwen3.5's design, so it reads everything again for every move. Measured on the PC on 2026-12-13 with prompt v1 in letter mode, two games each, untrained, Q4_K_M:

| Model | With rules text | Without |
|---|---|---|
| Qwen3.5 0.8B | 2.15 s per move | 0.57 s |
| Qwen3 0.6B | 0.54 s | 0.42 s |

Both always answered with a legal move, lost both games, and nearly always chose the letter A. On the phone, Qwen3 0.6B was about as fast as on the PC, so the short prompt should meet goal 3 there too. That is checked on the phone before any training. If it is clearly slower, the owner decides whether to switch to Qwen3 0.6B. The baseline is measured with both prompts, because an untrained model has no other way to know the rules.

### 2. Labelled positions

A command writes one JSON line per position: the full position, the system and user text, the letter order, and the Teacher's `values` and `std_errors` for every legal move.

- **Source of round 1:** seeded games between Careful and Patient, and Careful against itself. In about 10% of decisions a random legal move is played, so that the data also contains untidy hands. Greedy stays out: it is the yardstick.
- **Kept:** decisions with at least two legal moves, duplicates removed, at most 8 positions per game.
- **Rare decisions:** at least 20% of the positions offer a knock or gin. If fewer do, more are collected. The papers in our gin notebook name knocking as the most important decision.
- **Letters** are shuffled per position as in the app, so the model cannot learn a favourite letter.
- **Amount:** 20,000 for the comparison in step 3, then 50,000, 100,000 and up to 400,000, stopping when doubling the data no longer helps (see "Stop rules"). The card-games paper used 400,000 gin positions for its single-game model, but only 50,000 in its eight-game mix, with nearly the same gin score.

**Seeds are split and never mixed:**

| Seeds | Use |
|---|---|
| below 9,000,000 | training |
| 9,000,000–9,499,999 | choosing: 2,000 positions, and games between candidates |
| 9,500,000–9,999,999 | the final result only: 2,000 other positions, and the final games |

The positions for choosing and for the final result are labelled with 640 deals instead of 160, so that the ruler is finer than what it measures.

### 3. Training

A small Python project in `train/`: PyTorch, Transformers and PEFT, with pinned versions. One script trains, one merges and exports.

- **Target:** a softmax over the legal moves' values, `exp(value / T)`. `T` is in points: a small `T` means "only the best move counts", a large one "several are fine". `T` is chosen from 1, 2 and 4.
- **Loss:** cross-entropy between that target and the model's probabilities of the legal letters, measured at the one position where the app reads them. The same script with the whole target on the best move gives the comparison from approach B.
- **Starting settings:** LoRA on all linear layers, rank 32, alpha 32, batch 32, one pass over the data, cosine schedule, short warm-up. The sources' learning rates lie 20-fold apart (5e-5 to 1e-3), so 1e-4, 3e-4 and 1e-3 are tried.
- **No general chat data** is mixed in: this model only has to play. The step with reasons must check whether the model can still write, and can start from the saved adapter and data if not.

**The comparison, on 20,000 positions,** each judged on the positions for choosing:

1. learning rate and `T`, with values of all moves;
2. values of all moves against best move only;
3. the winner, trained without the rules text, against the same training with it. The short prompt is the plan, because with the rules text this model is too slow. If leaving the rules out costs more than 2% more value lost, the owner decides between strength, speed and another base model.

**Same numbers on both sides.** Before any full run, the untrained model's letter probabilities for 100 prompts are computed in Python and through `LlamadartClient` with an unquantized GGUF. They must agree within 0.01. This catches the likeliest silent bug, a different chat template: Qwen models can put an empty thinking block in front of the answer even with thinking turned off.

### 4. Learning from its own games

A model that only saw tidy bot games meets unfamiliar positions after its first mistake. So after the first full run:

1. the model plays Careful and Patient, with training seeds;
2. the Teacher labels the positions the model reached. The decision log already holds what the Teacher needs, the player's view;
3. training runs again from the base model on all data so far, with about half of it from the model's own games.

At most three rounds.

#### Planned addition: disagreement positions (owner's idea, 2026-12-16)

Not built yet. In the 400 games against Greedy, c100k and c200k played the same deals: each hand
is dealt from the game seed and the hand number. As long as both choose the same, their games stay
identical. Over all 400 games, 51 were won only by c200k and 28 only by c100k. The
place where two models first choose differently is the most informative position in a game: the
same position, two answers. The game's result after that mixes better play with different cards,
so the result is no label. The Teacher's values at that position are.

What the 400 decision logs show (2026-12-16):

- **The games split early:** 393 of 400 have a first disagreement, at decision 11 (median) of
  about 106 per game. Up to that point both runs saw exactly the same view and legal moves every
  time. After it, about 95 decisions follow with different cards, so a game's result says little
  about the one choice.
- **The disagreements are real:** score mode always plays the letter with the highest
  probability, without sampling, so a different answer is a different model, not chance.
- **Mostly discards:** first disagreements were 300 discards, 56 draws, 34 knock or gin and 3
  upcards. Discards are also where value lost has the most room left.

- **Where:** only training seeds (below 9,000,000; own games use blocks from 500,000). Test seeds
  never go into training, not even their disagreements.
- **How:**
  1. Two models play the same training seeds against the same bot, each with its own decision log.
  2. A new engine tool walks both logs per game and finds the first decision where the position
     is the same but the moves differ. It checks that the positions really match.
  3. It writes that position as a position line, like `own_positions.dart`.
  4. `label.dart` labels it as usual, so the Teacher says which of the two moves was better.
- **How many:** at most one per game, so about 1,000 from 1,000 games. Too few to matter alone,
  so the training mix weights them more heavily (for example 3×). The right weight is measured.
- **A larger variant (preferred, #174):** let the second model only *score* every position of the first model's
  own games (`value_lost.dart` already scores positions in score mode), and keep the positions
  where the two pick different moves. That finds every disagreement, not just the first per game,
  without playing extra games. It costs one scoring pass of about 0.1 s per position on the GPU.
  A first split near decision 11 of 106 suggests disagreement on roughly 5–10% of decisions, so
  several positions per game instead of one (an estimate, not measured).
- **When:** after c400k is trained, with c200k and c400k as the two models.
- **An analysis first (test seeds, never training):** let the Teacher label the 393 first
  disagreements of the c100k and c200k games and count which model was right, by kind. It shows
  where c200k's gain comes from. `own_positions.dart` refuses test seeds, so this needs its own
  small script whose output stays out of the training files.
- **Measure:** a round with disagreement positions against the same round without them, by value
  lost and 400 games against Greedy.

### 5. Measuring

**Value lost** is the main number while training: the Teacher's highest value minus the value of the move played, in points, averaged over the positions. It is also reported separately for drawing, discarding, and decisions where a knock or gin was possible. Greedy and Careful are measured on the same positions for comparison.

**Whole games** decide, because agreeing with a teacher does not guarantee winning:

- Candidates: 400 games against Greedy.
- Final: one chosen model, 1,000 games each against Greedy, Careful and Patient, with win rate, 95% Wilson interval, gin and undercut shares, fallbacks and seconds per move. At 1,000 games it needs about 53% to pass.

`match.dart` learns to play any bot from `botByName`, not only Greedy and Random. The final result is measured with the exact GGUF file that goes on the phone.

### 6. Export and app

- The LoRA is merged into the model and exported as GGUF, as Q4_K_M like the app's other models. The published quantization numbers are for an 8B model, so ours is measured: if Q4_K_M loses more than 5% more value than the unquantized file, use Q8_0.
- The catalog gets an entry "Qwen3.5 0.8B Gin". The entry fixes its answer mode to letters, and its prompt to the short form, whatever the app's setting says. The trained model can't be expected to answer in JSON.
- Wherever the app shows reasons, this model has none. The spectator screen must look right with that, not empty or stuck.
- **Hosting:** the app downloads models from Hugging Face, so the file needs a public repository there. The owner creates it and uploads the file.

## Where it runs

- **Positions and labels:** on the PC, in Dart, on all cores. Going by the estimate in #65, 400,000 labels should take hours, not days. Time 1,000 first.
- **Training:** on the owner's second machine, with an NVIDIA RTX 3080 and 32 GB RAM. NVIDIA cards are what the training tools are built for first, and Unsloth lists about 3 GB of graphics memory for LoRA on this model, so it should fit easily. The position files are copied over and the finished model is copied back. Nobody has trained on it yet, so time a small run first. Renting a GPU is only a fallback and needs the owner's yes.
- **Games:** on the PC's CPU through llamadart. Time 20 games before starting the long runs.

None of this runs in the repo's checks or in the factory. The factory can build the code; the owner starts the long runs by hand.

## Stop rules

- **More data:** stop when doubling it lowers value lost by less than 5%.
- **More rounds:** stop after three, or when a round lowers value lost by less than 5%.
- **Goal 1 missed after that:** stop and report. The next options, in this order, are full fine-tuning instead of LoRA, then another base model (Qwen3 0.6B or 1.7B). Each is the owner's decision.

## Testing

In the repo's checks:

- Prompt v2: shows all discards and the opponent's known cards, never a hidden card, and no hints.
- The position command: same arguments, same file; letters match the shuffled order; seeds outside the training range are refused for training data.
- Value lost, on hand-made values.
- The catalog entry always plays in letter mode; the spectator screen shows a player without reasons.

By hand, next to the training script:

- The target and the loss on three hand-made positions: a clear best move, a near-tie, and cautious values.
- The model can learn 100 positions almost perfectly. If it can't, something is broken.
- The comparison of letter probabilities from step 3.

Generated data, adapters and model files are not checked in. For each reported result, a short file in `docs/training/` records the settings, seeds, file checksums and numbers.

## Order of work

1. Prompt v2, `match.dart` against every bot, Qwen3.5 0.8B checked and measured untrained.
2. Position command with labels; value lost for bots and models. *(needs #65)*
3. `train/`, the probability check, the comparison on 20,000 positions. *(needs the Teacher to pass)*
4. Full run, then up to three rounds on the model's own games.
5. Final measurement, export, app entry.

Each step ends with a result the owner sees before the next one starts.

## Decided by the owner

- The first version is silent; "move, then reason" comes later.
- Approach A, with the early comparison against best move only.
- No hints in the prompt (from the first spec).
- Qwen3.5 0.8B is the only model in the first run; others may follow.
- The RTX 3080 machine is available for training.

## My calls (correct if wrong)

- Goal: beat Greedy; Careful is the stretch goal.
- The prompt shows all discards and the opponent's known cards, for every model.
- The seed split, the amounts, the limits (2%, 5%, 20%, 10%) and the number of games.
- No general chat data.
- The short prompt for the trained model, because of the measured speed.
- A public Hugging Face repository for the finished model.

## Left to the builder

- File formats and command names, the exact wording of prompt v2, the Python layout.
- How positions are spread over processor cores.
- Batch and memory settings that fit the machine.

## What the sources do and don't show

Background comes from the three NotebookLM notebooks on gin strategy, training small LLMs, and game-playing models. Numbers here were compared with the passages the notebooks quote, not with the full papers.

- **No source shows a model this small playing gin well.** "Can LLMs Master Complex Card Games?" (arXiv 2509.01328) reports gin only for 7–9B models. Its teacher was a simple rule bot playing a random opponent, and its three models went from between −0.53 and −0.36 to about 0.2 in the RLCard framework's own points, not win rates. The first spec wrongly suggested that its 0.5B–14B size comparison covered gin.
- **Base model:** a vendor's comparison of 15 models on 9 tasks (Distil Labs, March 2026) ranked Qwen3 0.6B best below 1B after fine-tuning, close behind Qwen3 1.7B. None of the tasks was a game, and Qwen3.5 was not tested, so choosing it rests on it being newer, its free licence (Apache 2.0) and its maker naming task-specific fine-tuning as a use.
- **Settings:** the card-games paper used rank 8, alpha 16, learning rate 1e-4, one pass. "Post-Training Science for SFT" (arXiv 2609.01244) found rank 64 best, rank 32 a cheaper alternative, and 1e-3 the best learning rate for Qwen3 from 0.6B up. NVIDIA's study (arXiv 2611.17072, 8B) favoured 5e-5 for short label answers. Hence the small sweep.
- **Evaluation:** in the gin study (arXiv 2607.06854), a small network learned to copy its guide, an imperfect LLM, almost perfectly and still won almost no games. The authors can't say whether the guide or the network's size was the reason, so this could happen to us too. In Alpha-Kitten (arXiv 2611.40291), 15% of trios of top agents beat each other in a circle. Hence whole games against several opponents.
- **Not covered anywhere:** training time on our machines, quantization loss for this task, and learning from move values at this model size.
