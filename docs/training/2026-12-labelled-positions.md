# Labelled positions and value lost before training

Date: 2026-12-13 · Task 4 of `docs/superpowers/plans/2026-12-13-train-model-step-2.md`, step 2 of `docs/superpowers/specs/2026-12-13-train-small-model-design.md`

## Setup

- Code: master at `a20328c`.
- Machine: the main PC, AMD Ryzen AI 9 HX PRO 370, on the CPU, 24 jobs (the default).
- The Teacher check is in `2026-12-teacher-check.md`.
- The files stay out of git.

## Timing: 1,000 training labels

```
dart run bin/positions.dart --set train --count 1000 --seed 1 --teacher 160 --out train-1k.jsonl
```

211 games, 1,000 positions, 200 offering a knock or gin, 46 s. Labels are cheap: 20,000 take about 15 minutes, 400,000 about 5 hours.

## The files

| File | Command (in `engine/`, prompts in `llm/`) | Time | SHA-256 |
|---|---|---|---|
| `train-20k.jsonl` | `bin/positions.dart --set train --count 20000 --seed 1 --teacher 160` | 948 s | `7ba32c2f04784a07063c95ca9b259460f09cd9867c3f5db3a9c13a9ea657fb3a` |
| `choose.jsonl` | `bin/positions.dart --set eval --count 2000 --seed 9000000 --teacher 640` | 338 s | `8390cacd6880fc60c8836a5791ed27ea6d936e32b1dfc66d3bdd63deaafba2fa` |
| `train-20k.prompted.jsonl` | `bin/prompts.dart --in train-20k.jsonl` | 2 s | `af75e2f0a6465c1de07d323ffa40d77da47d415c697454f95677094b660430a0` |
| `choose.prompted.jsonl` | `bin/prompts.dart --in choose.jsonl` | 1 s | `26c5ac5bf983ce6348a59393b8f2a975b7796216c1097e4b29793b0189a663c7` |

- Training: 3,795 games (seeds 1–3,795), 20,000 positions, 4,000 (20%) offering a knock or gin.
- Choosing: 2,000 positions from seeds from 9,000,000; 1,012 draws, 871 discards, 117 (6%) knock or gin. The 20% rule applies only to training positions, so this set keeps how often each kind comes up in games.

## Value lost on the choosing positions

Points per decision below the Teacher's best move (640 deals per position).

```
dart run bin/value_lost.dart --positions choose.jsonl --players greedy,careful,patient
dart run bin/value_lost.dart --positions choose.jsonl --players random
```

In `llm_llamadart/`, the untrained model, the same file as in `2026-12-untrained-baseline.md`:

```
dart run bin/value_lost.dart --model Qwen3.5-0.8B-Q4_K_M.gguf --positions choose.jsonl --rules no
```

| Player | All | Draw (1,012) | Discard (871) | Knock or gin (117) |
|---|---|---|---|---|
| Greedy | 1.34 | 0.45 | 2.26 | 2.21 |
| Careful | 1.40 | 0.45 | 1.93 | 5.60 |
| Patient | 1.62 | 0.45 | 2.26 | 6.98 |
| Random | 3.56 | 2.01 | 5.37 | 3.56 |
| Qwen3.5 0.8B, untrained | 4.23 | 2.15 | 5.13 | 15.58 |

The model: 2,000 decisions, no fallbacks, 0.60 s per decision (p95 0.79), 1,215 s.

## What the numbers say

- **The untrained model is no better than random.** It is close to Random on draws and discards, and far worse on knock or gin: Random always ends the hand when it can, while the model picks a letter with no regard to the move and often passes up a knock or gin.
- **Value lost does not rank different players.** Greedy loses the fewest points, yet Careful beats it in 70% of games (`2026-12-teacher-check.md`). The gap is knock or gin: Careful and Patient often wait where the Teacher knocks. Value lost compares models trained the same way; games decide the final result.
- **The three bots draw alike.** Careful and Patient draw as Greedy does (`careful_player.dart`, `patient_player.dart`), so their draw column is the same, and Patient discards as Greedy. The Teacher finds 0.45 points per draw above that rule.

## Next

Step 3 on the RTX 3080 PC: `docs/superpowers/plans/2026-12-13-train-model-step-3.md`, Task 5. Training should bring the model's value lost from 4.23 toward the bots' 1.3–1.6.
