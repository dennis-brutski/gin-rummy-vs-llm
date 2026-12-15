# Games: raw or cautious values

Date: 2026-12-14/15 · before the big runs of `2026-12-comparison-runs.md`

Status: **train on cautious values.** Raw values won on value lost (1.04 against 1.30), but in games the
raw-value model lost clearly to Greedy and the cautious one did not. Value lost alone chose the wrong
target.

## Setup

- Code: master at `837896d`, with prompt v2 again (#152).
- Machine: the main PC, AMD Ryzen AI 9 HX PRO 370, on the CPU.
- Models: the runs `raw-t2` and `lr3e-4-t2` of `2026-12-comparison-runs.md` (20,000 positions, lr 3e-4,
  T=2, seed 1, prompt v2), merged, converted with llama.cpp `v1.1.1` and quantized:

| File | SHA-256 |
|---|---|
| `merged-F16.gguf` (raw) | `0542e26026970fa806af9ecf3498b828732528a1688426ed8668f6f4eabb1e90` |
| `merged-Q4_K_M.gguf` (raw) | `339cca04dc4dd17ffbb276da260ecc22e74c017a57f8fbe521ba9a7c529f86bb` |
| `cautious-F16.gguf` | `dbfd50cb48112ffda6634087da4e1637914271f5c52767c6e7c8dab6bc9bfe7a` |
| `cautious-Q4_K_M.gguf` | `091c15bf8d19c7c748f0f9cb2aeac187b404e0556ff0260a71d602d68cc8aa32` |

## The Teacher without caution

The Teacher that passed its check (`2026-12-teacher-check.md`) keeps Careful's move unless another is
better by more than 2 standard errors. Raw values are its numbers without that margin. Seeds 1–500, as in
the check:

```
dart run bin/evaluate.dart --players teacher:160:0,greedy,careful --games 500 --seed 1
dart run bin/evaluate.dart --players teacher:640:0,greedy --games 500 --seed 1
```

| Teacher | Against Greedy | Against Careful |
|---|---|---|
| margin 2, 160 deals (the check) | 68.0% [63.8–71.9] | 63.2% [58.9–67.3] |
| margin 0, 160 deals | 51.4% [47.0–55.8] | 56.2% [51.8–60.5] |
| margin 0, 640 deals | 67.8% [63.6–71.7] | |

With 160 deals, raw values are too noisy to play by: the best-looking move is often best by chance.
With 640 deals they play as well as the cautious Teacher, so the playouts are not the problem.

## Quantization

The raw model on the 2,000 choosing positions, `bin/value_lost.dart --rules no`:

| File | All | Draw | Discard | Knock or gin | s per decision |
|---|---|---|---|---|---|
| F16 | 1.02 | 0.62 | 1.35 | 1.95 | 0.71 |
| Q4_K_M | 1.06 | 0.62 | 1.41 | 2.14 | 0.63 |

Q4_K_M loses 4% more value than F16, below the 5% limit: Q4_K_M stays.

## Games against Greedy

400 games each, seeds 9,400,000–9,400,399, Q4_K_M, letters, no rules in the prompt:

```
dart run bin/match.dart --model <file> --vs greedy --mode score --rules no --games 400 --seed 9400000
```

| | Raw | Cautious |
|---|---|---|
| Value lost (choosing positions) | 1.04 | 1.30 |
| **Wins** | **21.8% [18.0–26.1]** (87) | **46.5% [41.7–51.4]** (186) |
| Points per game, model – Greedy | 135 – 275 | 234 – 258 |
| Gin / undercut (share of all hands) | 5.3% / 1.0% | 2.1% / 2.8% |
| Hands per game | 6.1 | 9.1 |
| Knocked when it could | 94% (959 of 1,015) | 85% (1,668 of 1,960) |
| Decisions, fallbacks | 31,180, 0 | 46,829, 0 |
| s per decision, mean / p95 | 0.62 / 0.80 | 0.61 / 0.79 |
| Time | 5 h 22 min | 7 h 53 min |

- **The cautious model is about level with Greedy**, the raw one loses clearly. The gap, 25 points, is
  far above chance.
- Neither beats Greedy yet: the goal needs the lower end of the interval above 50%.
  The cautious model trained on 100,000 positions does: 64.5% [59.7–69.0]
  (`2026-12-comparison-runs.md`, "Games against Greedy").

## The raw model's own positions

2,000 of the raw model's decisions in these games (with at least two legal moves, drawn with seed 1),
labelled with 640 deals by `bin/label.dart`:

| Value lost | All | Draw (1,019) | Discard (898) | Knock or gin (83) |
|---|---|---|---|---|
| the model's move | 1.40 | 0.84 | 1.79 | 3.96 |
| Greedy's move there | 1.88 | 1.02 | 2.60 | 4.78 |

- The model does worse in its own games than on the choosing positions (1.40 against 1.06).
- By these labels its moves are better than Greedy's would be, yet Greedy wins 78% of the games against
  it. Why is open.

## What this means

- **Value lost does not compare targets.** It is measured against the same noisy kind of values, so it
  favours the target that copies them. Within one target it stays a guide; every choice between targets,
  and every candidate, needs games.
- Raw values with 640 deals are an option for later: labelling takes about 4 times as long (about
  10–12 hours per 200,000 positions on this PC). Worth it only if cautious training stops improving.
- Next: cautious values on 100,000 of the 200,000 new positions, lr 3e-4 and 1.5e-4 (the owner chose 100,000
  over 50,000), then 400 games against Greedy.

## The new files

On this PC, in `train/` (not in git), with `--teacher 160` for training and `640` for choosing:

| File | Command | Time | SHA-256 |
|---|---|---|---|
| `choose-10k.jsonl` | `bin/positions.dart --set eval --count 10000 --seed 9000000 --teacher 640` | 31 min | `45a2abcb4eb0ebcacca26895f92873a685707462bdd6340a7e9d3934fb115df2` |
| `train-200k.jsonl` | `bin/positions.dart --set train --count 200000 --seed 1 --teacher 160` | 2 h 53 min | `afbdd3110e7c2b61d7f39cad99842b61f0be6b73c3b546dd9de26f20b17d39ab` |
| `choose-10k.prompted.jsonl` | `bin/prompts.dart` (v2) | 3 s | `e743cbffd7b1b0c93fb3cf4c2e2a557aceaa30883ca9ed2d544d585c685b1a3c` |
| `train-200k.prompted.jsonl` | `bin/prompts.dart` (v2) | 43 s | `6754d254e6142e2dc243b4b1cb0d2f10a1476114766ae2b9dbb09aa2cb8fac93` |

- Training: 37,757 games, 200,000 positions, 40,000 (20%) offering a knock or gin.
- Choosing: the first 2,000 lines are `choose.jsonl` and `choose.prompted.jsonl` exactly (same SHA-256 as
  in `2026-12-labelled-positions.md`), so all earlier results stay comparable.
