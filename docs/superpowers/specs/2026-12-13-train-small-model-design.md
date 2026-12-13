# Training a small model to play gin rummy: Design

Date: 2026-12-13 · Status: draft, waiting for the owner's approval

Replaces the section "Training (next project, after v1)" of `2026-12-10-gin-rummy-vs-llm-design.md`. The rules, the app and the engine bots stay as described there and in issues #64 and #65.

## Intent

The app's opponent is a language model on the phone. Untrained, small models play badly at every size we tried, and bigger was not clearly better. This project trains Qwen3 0.6B on the Teacher bot's judgement, so that the smallest and fastest model becomes an opponent worth playing. It is also the project's main experiment: how much gin can a very small LLM learn?

## Goals

1. A trained small model, Qwen3 0.6B unless the test in step 3 finds a better one, that **beats Greedy** over whole games: the lower end of the 95% interval of its win rate is above 50%.
2. Stretch goal: the same against Careful.
3. Quick turns: on the S24 Ultra, about 0.5 s per move in letter mode, as untrained Qwen3 0.6B in the spike (median 0.47 s). A slower model is the owner's decision.
4. It can be chosen in the app like any other model.
5. Every result can be repeated: seeds, data files, settings and prompt version are recorded with it.

## Non-goals

- **Explaining moves.** The first version is silent. Step two, later, is "move, then reason": the model picks its move as it does here, then explains it. Nothing here may block that.
- Online reinforcement learning, general chat ability, iPhone.

## Anti-goals (a failure even if the numbers look good)

- Winning through Greedy's help: a game in which a fallback move was played does not count as the model's.
- A model that only beats Greedy. Greedy is easy to exploit, so results against Careful and Patient are always reported too.
- Choosing a model on the same positions or games that the final result is reported on.

## Before this can start

- **#64 and #65 are merged and the Teacher passes its mark** (above 50% against Greedy, Careful and Patient at the lower end of the interval, 2,000 games each).
- **The Teacher's raw values pass too.** The Teacher plays its base move unless another is clearly better, but the model learns from the values of all moves. A player that simply takes the highest value could be much weaker than the Teacher: in an early trial, 10 deals per decision and playing the best average won only 15% against Greedy. So `teacher:160:0` (margin 0, always the highest value) runs through `evaluate.dart` too.
  - It passes the same mark: train on the values as they are.
  - It fails while the Teacher passes: train on **cautious values**, where each move's value is lowered by 2 × its standard error from `std_errors`. The base move has no such error, so it keeps its value. This copies the Teacher's own caution.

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
positions + Teacher  →   prompt v2, letters  →   Qwen3 0.6B + LoRA      →   GGUF  →  match.dart, app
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

Then untrained Qwen3 0.6B in letter mode is measured with v2. That baseline is the first result.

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
3. the winner with and without the rules text. If leaving it out costs at most 2% more value lost, the trained model uses the short prompt, which makes training cheaper.

**Which base model.** Once these settings are found with Qwen3 0.6B, Qwen3.5 0.8B and Qwen3 1.7B are each trained once on the same 20,000 positions with the same settings. A second run with another learning rate is allowed only if a model clearly failed to learn. All three are compared on value lost and on seconds per move on the phone.

- Qwen3 0.6B stays unless another model loses at least 10% less value.
- If only Qwen3 1.7B manages that, the owner decides: it took about 1.1 s per move in the spike, and its full run takes roughly three times as long.
- Qwen3.5 0.8B may be slower than its size suggests: llama.cpp often can't reuse the start of a prompt with its design. If it can't run through `LlamadartClient` in letter mode, it is out.

**Same numbers on both sides.** Before any full run, each untrained candidate's letter probabilities for 100 prompts are computed in Python and through `LlamadartClient` with an unquantized GGUF. They must agree within 0.01. This catches the likeliest silent bug, a different chat template: Qwen3 with thinking turned off still puts an empty thinking block in front of the answer.

### 4. Learning from its own games

A model that only saw tidy bot games meets unfamiliar positions after its first mistake. So after the first full run:

1. the model plays Careful and Patient, with training seeds;
2. the Teacher labels the positions the model reached. The decision log already holds what the Teacher needs, the player's view;
3. training runs again from the base model on all data so far, with about half of it from the model's own games.

At most three rounds.

### 5. Measuring

**Value lost** is the main number while training: the Teacher's highest value minus the value of the move played, in points, averaged over the positions. It is also reported separately for drawing, discarding, and decisions where a knock or gin was possible. Greedy and Careful are measured on the same positions for comparison.

**Whole games** decide, because agreeing with a teacher does not guarantee winning:

- Candidates: 400 games against Greedy.
- Final: one chosen model, 1,000 games each against Greedy, Careful and Patient, with win rate, 95% Wilson interval, gin and undercut shares, fallbacks and seconds per move. At 1,000 games it needs about 53% to pass.

`match.dart` learns to play any bot from `botByName`, not only Greedy and Random. The final result is measured with the exact GGUF file that goes on the phone.

### 6. Export and app

- The LoRA is merged into the model and exported as GGUF, as Q4_K_M like the app's other models. The published quantization numbers are for an 8B model, so ours is measured: if Q4_K_M loses more than 5% more value than the unquantized file, use Q8_0.
- The catalog gets an entry named after the chosen model, such as "Qwen3 0.6B Gin". The entry fixes its answer mode to letters, and its prompt to the short form if step 3 chose that, whatever the app's setting says. The trained model can't be expected to answer in JSON.
- Wherever the app shows reasons, this model has none. The spectator screen must look right with that, not empty or stuck.
- **Hosting:** the app downloads models from Hugging Face, so the file needs a public repository there. The owner creates it and uploads the file.

## Where it runs

- **Positions and labels:** on the PC, in Dart, on all cores. Going by the estimate in #65, 400,000 labels should take hours, not days. Time 1,000 first.
- **Training:** on the PC's AMD graphics chip first. Unsloth's AMD page lists this chip family as supported, but nobody has tried it on this machine. If a 20,000-position run does not work or would take more than a night, rent a GPU (Hugging Face listed $0.40–1.00 per hour on 2026-12-13). **Nothing is rented without the owner's yes**, with an estimate of the total cost.
- **Games:** on the PC's CPU through llamadart. Time 20 games before starting the long runs.

None of this runs in the repo's checks or in the factory. The factory can build the code; the owner starts the long runs by hand.

## Stop rules

- **More data:** stop when doubling it lowers value lost by less than 5%.
- **More rounds:** stop after three, or when a round lowers value lost by less than 5%.
- **Goal 1 missed after that:** stop and report. The next options, in this order, are full fine-tuning instead of LoRA, then a larger model. Each is the owner's decision.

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

1. Prompt v2, `match.dart` against every bot, untrained baseline.
2. Position command with labels; value lost for bots and models. *(needs #65)*
3. `train/`, the probability check, the comparisons on 20,000 positions, then the choice of base model. *(needs the Teacher to pass)*
4. Full run, then up to three rounds on the model's own games.
5. Final measurement, export, app entry.

Each step ends with a result the owner sees before the next one starts.

## Decided by the owner

- The first version is silent; "move, then reason" comes later.
- Approach A, with the early comparison against best move only.
- No hints in the prompt (from the first spec).
- Three base models are tested on a small data set before the full run.

## My calls (correct if wrong)

- Qwen3 0.6B is the default, and another model must lose at least 10% less value to replace it.
- Goal: beat Greedy; Careful is the stretch goal.
- The prompt shows all discards and the opponent's known cards, for every model.
- The seed split, the amounts, the limits (2%, 5%, 20%, 10%) and the number of games.
- No general chat data.
- Training on the PC first, a rented GPU only after a yes.
- A public Hugging Face repository for the finished model.

## Left to the builder

- File formats and command names, the exact wording of prompt v2, the Python layout.
- How positions are spread over processor cores.
- Batch and memory settings that fit the machine.

## What the sources do and don't show

Background comes from the three NotebookLM notebooks on gin strategy, training small LLMs, and game-playing models. Numbers here were compared with the passages the notebooks quote, not with the full papers.

- **No source shows a 0.6B model playing gin well.** "Can LLMs Master Complex Card Games?" (arXiv 2509.01328) reports gin only for 7–9B models. Its teacher was a simple rule bot playing a random opponent, and its three models went from between −0.53 and −0.36 to about 0.2 in the RLCard framework's own points, not win rates. The first spec wrongly suggested that its 0.5B–14B size comparison covered gin.
- **Base model:** a vendor's comparison of 15 models on 9 tasks (Distil Labs, March 2026) ranked Qwen3 0.6B best below 1B after fine-tuning, close behind Qwen3 1.7B. None of the tasks was a game, and Qwen3.5 was not tested.
- **Settings:** the card-games paper used rank 8, alpha 16, learning rate 1e-4, one pass. "Post-Training Science for SFT" (arXiv 2609.01244) found rank 64 best, rank 32 a cheaper alternative, and 1e-3 the best learning rate for Qwen3 from 0.6B up. NVIDIA's study (arXiv 2611.17072, 8B) favoured 5e-5 for short label answers. Hence the small sweep.
- **Evaluation:** in the gin study (arXiv 2607.06854), a small network learned to copy its guide, an imperfect LLM, almost perfectly and still won almost no games. The authors can't say whether the guide or the network's size was the reason, so this could happen to us too. In Alpha-Kitten (arXiv 2611.40291), 15% of trios of top agents beat each other in a circle. Hence whole games against several opponents.
- **Not covered anywhere:** training time on our machine, quantization loss for this task, and learning from move values at this model size.
