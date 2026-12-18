# Comparison runs: learning rate × temperature

Status on 2026-12-18: the grid, the follow-ups, the seed checks, the raw-value runs and the prompt v3
runs are done. Lowest value lost: **lr 3e-4, T=2, raw values, prompt v2** (1.04, mean of 3 seeds). But
in games the raw-value model lost clearly to Greedy (21.8%) and the cautious one did not (46.5%), so the
big runs use **cautious values** (`2026-12-games-raw-vs-cautious.md`). With 100,000 positions,
lr 3e-4: **1.03** (from 1.30 with 20,000); lr 1.5e-4 is not better (1.06). The lr 3e-4 model wins
**64.5% [59.7–69.0]** of 400 games against Greedy: the first model that beats it. With 200,000
positions: **1.00**, only 2.9% lower, so the stop rule ends the growth of the Teacher data; next is
the round on the model's own games. Yet in games the 200,000 model wins **70.3% [65.6–74.5]** against
Greedy, significantly more than c100k on the same seeds (sign test p = 0.013). With 400,000
positions: **0.97**, again only 3.0% lower, most of it in knock or gin (0.88 to 0.73), but in games
its Q8_0 file wins 68.8% against Greedy, level with c200k. The labels had a flaw (taking face-up cards
that make no meld); the 200,000 positions are relabelled with the fixed Teacher
(`2026-12-meld-only-teacher.md`), and c200k-meld is the next run.

## Context

- **Goal:** teach Qwen3.5 0.8B to play gin rummy well enough to run on a phone
  (spec: `docs/superpowers/specs/2026-12-13-train-small-model-design.md`).
- **Teacher:** for each position, a search (160 deals, margin 2) values every legal move in game
  points. The Teacher beat every bot over 500 games (`docs/training/2026-12-teacher-check.md`).
- **Data** (`docs/training/2026-12-labelled-positions.md`):
  - training: 20,000 labelled positions (`train-20k.prompted.jsonl`, seeds below 9,000,000);
  - choosing: 2,000 positions the model never trains on (`choose.prompted.jsonl`, seeds
    9,000,000–9,499,999): 1,012 draw, 871 discard, 117 knock or gin.
- **Hardware:** RTX 3080 (10 GB) under WSL, about 13–14 positions/s, about 27 minutes a run
  (25 training, 2 judging).
- **Fixed in every run:** LoRA on all linear layers, rank 32, alpha 32, bf16; 1 epoch;
  batch 32 (micro-batch 16, gradient checkpointing); cosine schedule with 3% warm-up; seed 1;
  cautious values (value − 2 × standard error); no rules in the prompt.

```bash
uv run train.py --train train-20k.prompted.jsonl --choose choose.prompted.jsonl \
  --lr <lr> --temperature <T> --out runs/lr<lr>-t<T>
```

## What the 9 runs test

Same model, same data; only two settings change, three values each: a 3 × 3 grid.

**Learning rate (lr):** how big a step the model takes after each batch.

| lr | Meaning |
|---|---|
| 1e-4 | small steps: steady, but may learn too little in one pass |
| 3e-4 | medium |
| 1e-3 | large steps: learns fast, but may overshoot and forget earlier lessons |

**Temperature (T):** how the Teacher's move values become the answer the model learns
(softmax of value / T). Example: the Teacher values move A at +10, B at +8, C at +2 points.

| T | Target | Meaning |
|---|---|---|
| 1 | A 88%, B 12%, C 0% | sharp: almost only the best move |
| 2 | A 72%, B 27%, C 1% | middle: close moves share the weight |
| 4 | A 57%, B 35%, C 8% | soft: also learns which moves are "almost as good" |

A low T teaches "pick the best move". A high T also teaches the ranking of the others, which can
help or blur the best choice.

## How runs are compared

**Value lost:** on each choosing position, the Teacher's best value minus the value of the move
the model picks, in game points; averaged over the 2,000 positions. 0 = always the Teacher's
choice. Lower is better.

The training loss is **not** comparable across temperatures: each T has its own floor (the
target's entropy), so T=1 always shows the lowest loss.

## Results

Value lost on the 2,000 choosing positions:

| | T=1 | T=2 | T=4 |
|---|---|---|---|
| **lr 1e-4** | 1.42 | 1.35 | 1.39 |
| **lr 3e-4** | **1.27** | 1.30 | 1.28 |
| **lr 1e-3** | 4.16 | 4.41 | 1.75 |

By decision kind, with the bots and the untrained model for reference:

| Player | All | Draw | Discard | Knock or gin | Pos/s |
|---|---|---|---|---|---|
| lr1e-4-t1 | 1.42 | 0.84 | 1.96 | 2.31 | 14.0 |
| lr1e-4-t2 | 1.35 | 0.79 | 1.92 | **1.91** | 13.2 |
| lr1e-4-t4 | 1.39 | 0.73 | 2.03 | 2.25 | 13.6 |
| **lr3e-4-t1** | **1.27** | 0.57 | 1.90 | 2.66 | 13.3 |
| lr3e-4-t2 | 1.30 | 0.69 | 1.89 | 2.23 | 13.6 |
| lr3e-4-t4 | 1.28 | 0.60 | **1.86** | 2.95 | 13.6 |
| lr1e-3-t1 | 4.16 | 1.51 | 5.55 | 16.64 | 13.6 |
| lr1e-3-t2 | 4.41 | 2.02 | 5.41 | 17.61 | 13.6 |
| lr1e-3-t4 | 1.75 | 1.15 | 2.34 | 2.57 | 13.6 |
| *Greedy* | *1.34* | *0.45* | *2.26* | *2.21* | |
| *Careful* | *1.40* | *0.45* | *1.93* | *5.60* | |
| *Patient* | *1.62* | *0.45* | *2.26* | *6.98* | |
| *Random* | *3.56* | *2.01* | *5.37* | *3.56* | |
| *Untrained model* | *4.23* | *2.15* | *5.13* | *15.58* | |

Training loss by tenth of the run, and mean loss on the choosing positions:

| Run | Loss by tenth | Choosing loss |
|---|---|---|
| lr1e-4-t1 | 1.5887 1.3162 1.1538 1.0780 1.0024 0.9645 0.9307 0.9091 0.9265 0.8370 | 0.9841 |
| lr1e-4-t2 | 1.6162 1.3922 1.2759 1.1938 1.1360 1.1223 1.0915 1.0672 1.0799 1.0145 | 1.1687 |
| lr1e-4-t4 | 1.6565 1.5149 1.4425 1.3773 1.3492 1.3542 1.3099 1.3078 1.3051 1.2695 | 1.3520 |
| lr3e-4-t1 | 1.5345 1.3132 1.1473 1.1020 1.0141 0.9613 0.9107 0.8844 0.8801 0.8013 | 0.9489 |
| lr3e-4-t2 | 1.5929 1.3982 1.2484 1.1914 1.1264 1.1063 1.0631 1.0467 1.0413 0.9807 | 1.1425 |
| lr3e-4-t4 | 1.6163 1.4912 1.4086 1.3511 1.3333 1.3382 1.2842 1.2837 1.2722 1.2384 | 1.3305 |
| lr1e-3-t1 | 1.6958 1.6774 1.6389 1.6144 1.6083 1.6167 1.5926 1.5956 1.5949 1.5451 | 1.4437 |
| lr1e-3-t2 | 1.6801 1.6571 1.6594 2.0486 1.7483 1.7178 1.6716 1.6566 1.6561 1.6205 | 1.5341 |
| lr1e-3-t4 | 1.6661 1.6001 1.5917 1.5458 1.5747 1.5815 1.4800 1.4342 1.4093 1.3540 | 1.4102 |

## Follow-up runs

Both with lr 3e-4 and T=1 on the same files; one setting changed each.

| Run | All | Draw | Discard | Knock or gin | Choosing loss | Pos/s |
|---|---|---|---|---|---|---|
| lr3e-4-t1 (the winner) | 1.27 | 0.57 | 1.90 | 2.66 | 0.9489 | 13.3 |
| `--target best` | 1.34 | 0.76 | 1.86 | 2.43 | 0.8239 | 13.5 |
| `--rules yes` | 1.24 | 0.53 | 1.84 | 2.91 | 0.9458 | 6.0 |

Loss by tenth:

- best: 1.5669 1.3132 1.0783 1.0188 0.9562 0.8493 0.8363 0.8105 0.7849 0.6948
- rules: 1.5441 1.3225 1.1459 1.0715 0.9910 0.9448 0.9002 0.8617 0.8605 0.7841

- **Learning all values beats copying the best move** (1.27 against 1.34, about 5%), mostly on draws.
  The choosing loss of `best` has another target, so it can't be compared.
- **The rules help little and cost a lot:** 1.24 against 1.27. Leaving them out costs about 2.4% (from the
  rounded numbers), just above the 2% at which the owner decides. With one run each, that may be
  chance. Training with the rules is 2.2 times slower.

## How much is chance

The winner (lr 3e-4, T=1) again, with only the seed changed:

| Seed | All | Draw | Discard | Knock or gin | Choosing loss | Pos/s |
|---|---|---|---|---|---|---|
| 1 | 1.27 | 0.57 | 1.90 | 2.66 | 0.9489 | 13.3 |
| 2 | 1.32 | 0.66 | 1.91 | 2.66 | 0.9475 | 13.1 |
| 3 | 1.34 | 0.62 | 1.99 | 2.59 | 0.9395 | 13.5 |
| **Mean** | **1.31** | 0.62 | 1.93 | 2.64 | 0.9453 | |

- The standard deviation is about 0.04, so seed 1 was lucky: **the number to beat is 1.31**, not 1.27.
- Two single runs must differ by about 0.1 before it means much. All comparisons above are single
  runs with seed 1. The temperatures at lr 3e-4, `best` against `values`, and the rules are therefore
  undecided; only lr 1e-3 is clearly worse.
- The model is about level with Greedy (1.34) on this measure, not clearly better.

## Observations

- **The learning rate decides.** All three lr 3e-4 runs (1.27–1.30) beat all three lr 1e-4 runs
  (1.35–1.42), and Greedy (1.34).
- **lr 1e-3 is too large.** With T=1 and T=2 the loss barely fell (with T=2 it jumped to 2.05 in the
  fourth tenth) and the model plays about as badly as untrained (4.16 and 4.41 against 4.23).
  T=4 recovered late and reached 1.75.
- **The temperature hardly matters at lr 3e-4.** 1.27, 1.30 and 1.28 are too close to call with one
  run each. T=1 is chosen because it has the lowest value lost, not because it is proven better.
- **Knock or gin is noisy:** only 117 positions, and a missed gin costs about 20 points, so two or
  three misses move the column by 0.5. T=1 (2.66) is weaker there than T=2 (2.23).
- **Discards have the most room:** 1.90 for the winner, hardly better than Careful (1.93).
- The winner is far better than the untrained model (1.27 against 4.23), but still behind the
  Teacher with only 20 deals (1.17).

## The target: cautious or raw values

All runs so far learned cautious values (value − 2 × standard error). The error is that of the
difference to Careful's move, so Careful's move is never lowered and all others are. On the 20,000
training positions, the cautious target puts 78% of its weight (T=1) on Careful's move, the raw one 47%.

Check without training (2026-12-14): the 2,000 choosing positions labelled again with other random
deals, then value lost of the best move by each rule, against the 640-deal labels:

| New labels | Cautious | Raw |
|---|---|---|
| 20 deals | 1.22 | 1.53 |
| 40 deals | 1.05 | 1.09 |
| 80 deals | 0.92 | 0.80 |
| **160 deals (as in training)** | **0.80** | **0.60** |
| 320 deals | 0.65 | 0.43 |
| 640 deals | 0.52 | 0.29 |

Caution helps with few deals and hurts from 80 on. With 160 deals the raw values are better on draws
(0.34 against 0.37), discards (0.97 against 1.37) and knock or gin (0.14 against 0.27). More training
data can average out the noise of raw values, but not the pull towards Careful. Both sides use the
Teacher's own playouts, so this shows better labels, not yet a stronger player.

### Training on raw values

lr 3e-4, seed 1, `--values raw`, same files (2026-12-14):

| Run | All | Draw | Discard | Knock or gin | Choosing loss | Pos/s |
|---|---|---|---|---|---|---|
| cautious, T=1 (mean of 3 seeds) | 1.31 | 0.62 | 1.93 | 2.64 | 0.9453 | |
| cautious, T=2 | 1.30 | 0.69 | 1.89 | 2.23 | 1.1425 | 13.6 |
| raw, T=1 | 1.14 | 0.70 | 1.50 | 2.16 | 1.1564 | 13.0 |
| **raw, T=2** | **1.04** | 0.64 | **1.37** | **1.95** | 1.2548 | 13.8 |
| *Greedy* | *1.34* | *0.45* | *2.26* | *2.21* | | |

Loss by tenth:

- raw-t1: 1.6060 1.4944 1.4275 1.3736 1.3342 1.2936 1.2350 1.2354 1.2134 1.1676
- raw-t2: 1.6237 1.5178 1.4566 1.4089 1.3816 1.3638 1.3073 1.3005 1.2917 1.2574

- **Raw values win clearly.** 1.04 against 1.30 at T=2 and 1.14 against 1.31 at T=1: both gaps are
  well over the 0.1 that one run can be off by chance. The gain is almost all in discards
  (1.37 against about 1.90), as the check without training predicted (0.97 against 1.37).
- **The model now beats Greedy on this measure** (1.04 against 1.34), and is the first run better than
  the Teacher with 20 deals (1.17). Draws are still behind every bot (0.64 against 0.45).
- **T=2 beats T=1 by 0.10**, right at the chance limit. Plausible: raw values are noisier, and a softer
  target spreads the weight over moves the noise can't separate. Not yet proven.
- The choosing loss is higher with raw values because the target is more spread (47% on Careful's move
  instead of 78%); it can't be compared with the cautious runs.

### Raw values: temperature and seeds

lr 3e-4, `--values raw`, same files (2026-12-14, RTX 3080):

| Run | All | Draw | Discard | Knock or gin | Choosing loss | Pos/s |
|---|---|---|---|---|---|---|
| raw, T=2, seed 1 | 1.04 | 0.64 | 1.37 | 1.95 | 1.2548 | 13.8 |
| raw, T=2, seed 2 | 1.05 | 0.61 | 1.39 | 2.36 | 1.2620 | 13.6 |
| raw, T=2, seed 3 | 1.04 | 0.57 | 1.42 | 2.33 | 1.2587 | 13.6 |
| **raw, T=2 (mean)** | **1.04** | 0.61 | 1.39 | 2.21 | 1.2585 | |
| raw, T=4, seed 1 | 1.05 | 0.56 | 1.48 | 2.07 | 1.3820 | 13.5 |
| raw, T=1, seed 1 | 1.14 | 0.70 | 1.50 | 2.16 | 1.1564 | 13.0 |

Loss by tenth:

- raw-t2-s2: 1.6225 1.4434 1.4127 1.3983 1.3877 1.3508 1.3406 1.3116 1.2919 1.2812
- raw-t2-s3: 1.6136 1.4860 1.4464 1.4127 1.3614 1.3677 1.3121 1.2845 1.3025 1.2738
- raw-t4: 1.6366 1.5592 1.5103 1.4734 1.4582 1.4647 1.4234 1.4151 1.4109 1.3855

- **The number to beat is 1.04.** The three seeds give 1.04, 1.05 and 1.04 (two decimals): raw
  values vary far less between seeds than cautious ones (1.27–1.34), so smaller gaps now count.
- **T=2 and T=4 are level** (1.04 against 1.05). T=4 is better on draws (0.56) and worse on discards
  (1.48). T=2 stays, since it has three seeds.
- **T=1 is worse** (1.14, one run), 0.10 above the T=2 mean, well past the seed spread of T=2.
- Knock or gin still swings by about 0.4 between seeds (117 positions), as before.

## Prompt v3 against v2

Prompt v3 (#122) adds two lines to v2: the cards the opponent threw and the cards it refused, for the
whole hand. Same 20,000 and 2,000 positions with the v3 text, lr 3e-4, T=2, `--values raw`
(2026-12-14, RTX 3080):

| Run | All | Draw | Discard | Knock or gin | Choosing loss | Pos/s |
|---|---|---|---|---|---|---|
| v3, seed 1 | 1.12 | 0.76 | 1.44 | 1.97 | 1.2651 | 12.3 |
| v3, seed 2 | 1.09 | 0.61 | 1.47 | 2.36 | 1.2628 | 12.3 |
| v3, seed 3 | 1.08 | 0.58 | 1.49 | 2.42 | 1.2666 | 12.4 |
| v3 (mean) | 1.10 | 0.65 | 1.47 | 2.25 | 1.2648 | |
| **v2 (mean of 3 seeds)** | **1.04** | 0.61 | 1.39 | 2.21 | 1.2585 | |

Loss by tenth:

- v3-raw-t2-s1: 1.6134 1.5139 1.4655 1.4085 1.3754 1.3644 1.3082 1.2992 1.2959 1.2566
- v3-raw-t2-s2: 1.6249 1.4461 1.4136 1.3918 1.3894 1.3472 1.3411 1.3096 1.2845 1.2807
- v3-raw-t2-s3: 1.6138 1.4941 1.4371 1.4104 1.3635 1.3636 1.3057 1.2871 1.3044 1.2788

- **v3 is not better, so v2 stays.** All three v3 seeds (1.08–1.12) are behind all three v2 seeds
  (1.04–1.05), and the choosing loss is higher too. Most of the gap is in discards (1.47 against 1.39),
  where the extra lines were meant to help.
- v3's prompts are longer: training is about 10% slower (12.3 against 13.6 positions/s).
- Only tested with 20,000 positions. A larger set might teach the model to use the extra lines.

## 100,000 positions

The first two big runs: prompt v2, `--values cautious`, T=2, the first 100,000 positions of
`train-200k.prompted.jsonl`, the same 2,000 choosing positions, seed 1 (2026-12-15, RTX 3080). The
20,000-position run with the same settings (`lr3e-4-t2` above) for comparison:

| Run | All | Draw | Discard | Knock or gin | Choosing loss | Pos/s |
|---|---|---|---|---|---|---|
| lr3e-4-t2, 20,000 | 1.30 | 0.69 | 1.89 | 2.23 | 1.1425 | 13.6 |
| **c100k-lr3e-4-t2** | **1.03** | **0.42** | 1.74 | **0.89** | **1.0483** | 12.3 |
| c100k-lr1.5e-4-t2 | 1.06 | 0.44 | **1.71** | 1.49 | 1.0579 | 12.4 |
| *Greedy* | *1.34* | *0.45* | *2.26* | *2.21* | | |

Loss by tenth:

- c100k-lr3e-4-t2: 1.3646 1.1051 1.0121 1.0027 0.9695 0.9194 0.9089 0.8680 0.8854 0.8710
- c100k-lr1.5e-4-t2: 1.3687 1.0988 1.0045 0.9933 0.9639 0.9179 0.9089 0.8713 0.8976 0.8827

- **Five times the data lowers value lost by 21%** (1.30 to 1.03), far more than the 5% stop rule and
  the seed spread (about 0.04). The model now beats Greedy on every kind of decision on this measure.
  Draws (0.42) are better than every bot's; knock or gin fell the most (2.23 to 0.89).
- **lr 1.5e-4 is not better:** 1.06 against 1.03, within the seed spread. It is a little better on
  discards and worse on knocks, but knock or gin has only 117 positions. lr 3e-4 stays.
- Discards have the most room left (1.74).
- About 2 h 15 min per run, plus judging: 12.3 positions/s, a little below the 13.6 of the 20,000 runs.

The lr 3e-4 model, merged and converted as in `2026-12-games-raw-vs-cautious.md`:

| File | SHA-256 |
|---|---|
| `c100k-F16.gguf` | `c22296005bf0a9f21fae0690677adc439a4c54bde80531bf288f8e083350d997` |
| `c100k-Q4_K_M.gguf` | `a67d9c6ec0d0cedcbebbecd7b83abd7b6fd58897cffa8d9099f1cccb5b023d3a` |

On the owner's S24 Ultra (Q4_K_M, from the local models folder, #154) it takes about 1 s per move,
the target, and plays promising games (the owner's impression from a few matches, not measured).

### Games against Greedy

400 games, seeds 9,400,000–9,400,399, Q4_K_M, as in `2026-12-games-raw-vs-cautious.md`, but on the GPU
(Vulkan, `--device gpu`, #157); the 20,000-position models ran on the CPU. GPU and CPU arithmetic differ
slightly, so a rare move differs (in a 4-game check, 3 games came out identical); that does not change
a win rate.

```
dart run bin/match.dart --model ../train/c100k-Q4_K_M.gguf --vs greedy --mode score --rules no \
  --games 400 --seed 9400000 --device gpu
```

| Model | Value lost | **Games won** | Hands won | Points per game, model – Greedy | Points per won hand, model – Greedy | Gin / undercut |
|---|---|---|---|---|---|---|
| Raw, 20,000 | 1.04 | 21.8% [18.0–26.1] | 39.4% [37.5–41.3] | 135 – 275 | | 5.3% / 1.0% |
| Cautious, 20,000 | 1.30 | 46.5% [41.7–51.4] | 47.4% [45.8–49.0] | 234 – 258 | 17.2 – 16.2 | 2.1% / 2.8% |
| **c100k** | **1.03** | **64.5% [59.7–69.0]** (258) | 50.1% [48.5–51.8] | **267 – 215** | **20.0 – 15.7** | 5.7% / 6.8% |

- Hands won: the model's share of the hands someone won (one drawn hand in c100k), with a Wilson
  interval that is a little too narrow, because hands in the same game are not independent. Counted from
  the decision logs (each hand's start scores); `match.dart` prints it itself since #159.
- Points per won hand: without each game's last hand, whose points the logs do not show.
- Gin / undercut: as `match.dart` prints them, as a share of all hands.
- c100k: 8.6 hands per game, 44,574 decisions, 0 fallbacks, 0.11 s per decision (p95 0.14), about
  1 h 25 min.

- **c100k beats Greedy:** the lower end of the interval (59.7%) is above 50%, the goal of step 4. The
  first model that does.
- **It wins bigger hands, not more:** hands are level (50.1%), but a won hand brings it 20.0 points
  against Greedy's 15.7. It gins more than twice as often as the cautious 20,000 model and undercuts
  Greedy more often (5.7% and 6.8% against 2.1% and 2.8%), in line with the biggest gain in value lost,
  knock or gin (2.23 to 0.89).
- **Value lost and games agree here:** with the same target, 1.30 gave 46.5% and 1.03 gives 64.5%.
  Across targets they did not (raw: 1.04 and 21.8%), so games still decide.

## 200,000 positions

Same settings as c100k-lr3e-4-t2, on all 200,000 positions of `train-200k.prompted.jsonl`
(2026-12-16, RTX 3080). The run was stopped by accident and went on with `--resume` from the
checkpoint at step 4,600 of 6,250. The checkpoint holds the adapter, optimizer, schedule, data
order and random states, so the result counts like an uninterrupted run.

| Run | All | Draw | Discard | Knock or gin | Choosing loss | Pos/s |
|---|---|---|---|---|---|---|
| c100k-lr3e-4-t2 | 1.03 | 0.42 | 1.74 | 0.89 | 1.0483 | 12.3 |
| **c200k-lr3e-4-t2** | **1.00** | 0.42 | **1.70** | **0.88** | **1.0290** | 12.8 |

Loss by tenth: 1.2602 1.0284 0.9853 0.9431 0.9288 0.8909 0.8682 0.8439 0.8379 0.8280

- **The stop rule ends the data growth:** twice the data lowers value lost by 2.9% (1.03 to 1.00),
  less than the 5% the rule asks for (0.98 or below). The gap is also inside the seed spread (about
  0.04), so it may be partly chance.
- **Draws and knocks stay the same** (0.42; 0.89 to 0.88). Only discards improve a little
  (1.74 to 1.70), and they still have the most room left.
- The model now loses about 1 point per decision against the Teacher, and more of the same kind of
  positions barely changes that. The next data comes from the model's own games (the design's step
  4, `engine/bin/own_positions.dart`), where it meets the positions its own mistakes lead to.
- c200k plays the own games because it is the best model on value lost. Its games against Greedy
  (below) show a clear gain after all, although the gap in value lost is small.
- About 4 h 20 min of training at 12.8 positions/s.

The model, merged and converted as c100k (llama.cpp `v1.1.1`), for the own games and the phone:

| File | SHA-256 |
|---|---|
| `c200k-F16.gguf` | `a78ed83fae6121ab5cec478d3caa382b945f148193403ebbca2481805b0b491e` |
| `c200k-Q4_K_M.gguf` | `bd005022425bf6d024542ca64d06bd3f52c7689c2a074df106556e6142648d73` |

### Games against Greedy

400 games, the same seeds and settings as c100k (2026-12-16, GPU):

```
dart run bin/match.dart --model ../train/c200k-Q4_K_M.gguf --vs greedy --mode score --rules no \
  --games 400 --seed 9400000 --device gpu
```

| Model | Value lost | **Games won** | Hands won | Points per game, model – Greedy | Gin / undercut |
|---|---|---|---|---|---|
| c100k | 1.03 | 64.5% [59.7–69.0] (258) | 50.1% [48.5–51.8] | 267 – 215 | 5.7% / 6.8% |
| **c200k** | **1.00** | **70.3% [65.6–74.5]** (281) | 51.1% [49.4–52.8] | **274 – 197** | 7.0% / 7.9% |

- c200k: 8.2 hands per game (one drawn hand), 42,796 decisions, 0 fallbacks, 0.11 s per decision
  (p95 0.13). Log: `train/runs/c200k-gpu-vs-greedy.jsonl` (not in git).

Seed by seed (the same seed deals the same first hand in both runs):

| | c200k won | c200k lost |
|---|---|---|
| **c100k won** | 230 | 28 |
| **c100k lost** | 51 | 91 |

- **c200k is stronger than c100k.** Of the 79 games only one of them won, c200k won 51. An exact sign
  test gives p = 0.013. This paired test is stronger than the overlapping intervals.
- **Games show more than value lost:** 2.9% less value lost, but 5.8 points more games won, and the
  end margin against Greedy grows from +51 to +77 points per game. The stop rule looks at value lost
  only; whether this gain reopens the data growth is the owner's decision, not made here.
- **Hands are still about level** (51.1%): the gain again comes from bigger won hands and more gins.
  It is undercut a little more often (7.9% against 6.8%).

### Smoke test: c100k against c200k

The two models against each other, 20 seeds, then the same 20 seeds with the seats swapped
(2026-12-17, GPU, score mode, no rules). The seeds are the first 20 of the Greedy games: evaluation
seeds (from 9,000,000 up), never used for training:

```
dart run bin/h2h.dart ../train/c100k-Q4_K_M.gguf ../train/c200k-Q4_K_M.gguf 9400000 20 \
  ../train/runs/c100k-vs-c200k.jsonl
```

| | c100k | c200k |
|---|---|---|
| Games won of 40 | 19 | **21** |
| Points per game | 218 | **229** |
| Seeds won in both seats | 2 | **3** |

- **The deal decides, not the model.** In 15 of 20 seeds the same seat won with either model in it
  (seat 0 in 8, seat 1 in 7). Only 5 seeds say anything about the models, and c200k won 3 of them.
- **No difference shown:** 3 to 2 is p = 1.0 in a sign test. Seat 0 won 21 of 40, so seat 0 does not
  give an advantage of its own.
- **Too small to test the gap from the Greedy games.** There the models differed on 79 of 400 seeds
  (51 to 28). Here only 5 of 20 seeds were decisive, so a real test needs a few hundred seeds.
- 0 fallbacks for both models. Log: `train/runs/c100k-vs-c200k.jsonl` (not in git).

## 400,000 positions

Same settings as c200k-lr3e-4-t2, on all 400,000 positions of `train-400k.prompted.jsonl`
(2026-12-17, RTX 3080):

```
uv run train.py --train train-400k.prompted.jsonl --choose choose.prompted.jsonl \
  --values cautious --lr 3e-4 --temperature 2 --out runs/c400k-lr3e-4-t2
```

| Run | All | Draw | Discard | Knock or gin | Choosing loss | Pos/s |
|---|---|---|---|---|---|---|
| c100k-lr3e-4-t2 | 1.03 | 0.42 | 1.74 | 0.89 | 1.0483 | 12.3 |
| c200k-lr3e-4-t2 | 1.00 | 0.42 | 1.70 | 0.88 | 1.0290 | 12.8 |
| **c400k-lr3e-4-t2** | **0.97** | 0.43 | **1.64** | **0.73** | **1.0135** | 12.1 |

Loss by tenth: 1.1544 0.9784 0.9455 0.9102 0.8890 0.8561 0.8386 0.8234 0.8028 0.7994

- **The stop rule says stop again:** twice the data lowers value lost by 3.0% (1.00 to 0.97), less
  than the 5% the rule asks for (0.95 or below). Each doubling gives about 3%, and each gap is inside
  the seed spread (about 0.04).
- **Knock or gin gains most:** 0.88 to 0.73 (−17%), the biggest change by kind in any data run, but on
  only 117 positions. Discard improves a little (1.70 to 1.64); draw has not moved since 100,000.
- **Games decide, as with c200k:** there value lost fell 2.9% but games won against Greedy rose by 5.8
  points. Knocks and gins are where games swing, so c400k's games against Greedy come before any
  decision on the data.
- About 9 h 10 min of training at 12.1 positions/s (12,500 steps).

The model, merged and converted like c200k (llama.cpp `v1.1.1`):

| File | SHA-256 |
|---|---|
| `c400k-F16.gguf` | `0077526991d344018647d114ba468bca8c704e735ffd0f69f17f9c253d5c77d1` |
| `c400k-Q4_K_M.gguf` | `2655c7bc68fe5b510a945f3e3c1e6f3d9edbe3371e87bffde6386a777fee339b` |
| `c400k-Q8_0.gguf` | `95f920e51d4b0013937f147fce674ee27e33f017bd3f92c6473e948ddba82c5b` |
| `c200k-Q8_0.gguf` | `c1172bae232cb9b4aeac061c75dbbb67498f68fa040060690727356be814e9aa` |

### Quantization

The 2,000 choosing positions with `bin/value_lost.dart --rules no --device gpu` (2026-12-17), with
c200k's files for comparison (sizes: F16 1.5 GB, Q8_0 0.81 GB, Q4_K_M 0.53 GB):

| File | All | Draw | Discard | Knock or gin | s per decision |
|---|---|---|---|---|---|
| c400k F16 | 0.97 | 0.43 | 1.64 | 0.73 | 0.13 |
| c400k Q8_0 | 0.98 | 0.43 | 1.64 | 0.79 | 0.10 |
| c400k Q4_K_M | 0.99 | 0.43 | 1.64 | **0.95** | 0.10 |
| c200k Q8_0 | 1.00 | 0.42 | 1.69 | 0.88 | 0.11 |
| c200k Q4_K_M | 1.01 | 0.42 | 1.70 | **0.95** | 0.10 |

- **F16 gives the training run's numbers exactly,** so the conversion and llamadart agree with Python.
- **Q4_K_M passes the 5% rule:** 2.1% more value lost than F16 (c200k: 1%, against its 1.00).
- **But quantizing loses c400k's knock-or-gin gain:** 0.73 to 0.95 (+30%), the same 0.95 as
  c200k's Q4_K_M (its 0.88 grows by 8%). Draw and discard do not change. On 117 positions, 0.22 per
  position is about 26 points in total, perhaps one to three knock decisions.
- **As Q4_K_M files, c400k beats c200k only on discard** (1.64 against 1.70): 0.99 against 1.01 in
  all. c200k's 70.3% against Greedy was played with its Q4_K_M file, so it carried this loss too.
- **Q8_0 keeps most of it:** c400k's knock or gin 0.79 (F16 0.73), c200k's 0.88, the same as without
  quantization. As Q8_0 files, c400k is better on knock or gin (0.79 against 0.88) and discard (1.64
  against 1.69). On the PC's GPU Q8_0 is as fast as Q4_K_M; on the phone it is not measured.

### Games against Greedy

The same 400 seeds as c100k and c200k (from 9,400,000, GPU, score mode, no rules):

| Model | File | Games won |
|---|---|---|
| c200k | Q4_K_M | 70.3% [65.6–74.5] (281) |
| c200k | Q8_0 | 69.3% [64.6–73.6] (277) |
| c400k | Q8_0 | 68.8% [64.0–73.1] (275) |

- **No gain from 400,000 positions or from Q8_0:** all three are level. The knock-or-gin gain in value
  lost does not show in games.
- More positions with the same labels repeat their flaw: the Teacher's base move took face-up cards
  that make no meld (`2026-12-meld-only-teacher.md`).

Logs: `train/runs/c200k-q8-gpu-vs-greedy.jsonl`, `train/runs/c400k-q8-gpu-vs-greedy.jsonl` (not in
git).

## Chosen settings

Prompt v2, lr 3e-4, T=2, `--target values`, `--values cautious` (raw values lost in games), rank 32,
alpha 32, batch 32, 1 epoch, no rules in the prompt. The rules may help (1.24, one run, against a mean
of 1.31), but make training 2.2 times slower.

What our NotebookLM notebooks say about this (their summaries, not checked against the papers):

- **All values or the best move:** the chess paper (arXiv 2402.04494) also found values clearly better.
- **Rules:** nothing on leaving them out for one fixed task. The card-games paper kept them in.
- **Learning rate:** the best one drifts down as the data grows, by at most 3.1 times from 5,000 to
  395,000 examples. So try a lower one again on the larger sets.
- **Rank 32 and 1 epoch:** sensible. Go up to rank 64 only if more data stops helping.
- **Differences of 2–5%:** need about 3 runs with different seeds.

## Next

The data runs are done: 200,000 positions gave 1.00 and 400,000 gave 0.97, each only about 3% below
the run before, and c400k plays no better than c200k. Next:

1. **c200k-meld:** c200k's settings on the 200,000 positions relabelled by the fixed Teacher, then its
   games against Greedy and against c200k (`2026-12-meld-only-teacher.md`).
2. **Own-games round** with the better of the two: games against Careful and Patient on training
   seeds from 500,000, `own_positions.dart`, labelling with 160 deals, then a new run from the base
   model on the Teacher data plus the own positions. A 20-game trial gave 95 positions per game and
   0.04 s of labelling per position on 24 cores.
3. **SmolLM2 in score mode** (draft design `docs/superpowers/specs/2026-12-16-smollm2-score-mode-design.md`):
   135M and 360M on the same 100,000 positions, to see whether a much smaller model plays as well.
4. Rank 64 is the other lever the notebooks name once more data stops helping; not planned yet.
