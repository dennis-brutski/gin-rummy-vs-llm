# Untrained baseline: Qwen3.5 0.8B, prompt v2

Date: 2026-12-13 · Step 1 of `docs/superpowers/specs/2026-12-13-train-small-model-design.md`, Task 4 of `docs/superpowers/plans/2026-12-13-train-model-step-1.md`

## Setup

- Code: master at `99a998f` (#75).
- Model: `hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_K_M.gguf`, SHA-256 `bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517`.
- Machine: the main PC, AMD Ryzen AI 9 HX PRO 370, on the CPU through llamadart (`ComputeDevice.cpu`).
- Seeds from 9,400,000: the range for choosing, never for training.

## Wrong bot name

`dart run bin/match.dart --model x --vs gredy` printed the valid names and the usage line and exited with 64, without loading a model.

## Against Greedy, short prompt

```
dart run bin/match.dart --model Qwen3.5-0.8B-Q4_K_M.gguf --vs greedy --mode score --rules no --games 100 --seed 9400000
```

```
Qwen3.5-0.8B-Q4_K_M (score, prompt v2-short) vs greedy: wins 0/100  0.0% [0.0–3.7]
points per game: model 1, greedy 285  gin 0.0%  undercut 0.0%
decisions 3943  fallbacks 0  games with a fallback, never counted as wins: 0
seconds per decision: mean 0.60  p95 0.77
```

The model chose the letter A in 3,546 of 3,943 decisions (90%) and B in 394 (10%). The letters are shuffled, so this is a position bias, not a choice of moves.

## Runs stopped

The plan also had 100 games each against Careful and Patient with the short prompt, and against Greedy with the rules text (about 2.5 hours). The owner stopped them after the Greedy run: an untrained model that nearly always picks A was certain to score about 0% there too. Against Careful it had won 0 of 34 games when stopped.

The "before" number for training becomes the untrained model's value lost on the positions for choosing, measured in step 2 (#79). Unlike wins, it can show progress before the model wins any games.

## Phone

Not measured yet. Gate: on the S24 Ultra, about 1 s per move on average at most. If clearly slower, decide before training whether to switch to Qwen3 0.6B.

## Screenshots

Regenerated with `SCREENSHOTS=1 bash tool/check.sh test app/test/screenshots_test.dart`: only `screenshots/models.png` changed, which now shows Qwen3.5 0.8B.
