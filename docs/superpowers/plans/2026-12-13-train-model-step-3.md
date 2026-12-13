# Training a Small Model, Step 3: Training

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A Python project in `train/` that trains Qwen3.5 0.8B with LoRA on the Teacher's values, checks that Python and llamadart see the same letter probabilities, and exports the result as GGUF; then the comparison on 20,000 positions.

**Architecture:** Plain-Python code (`gin_train/data.py`: positions, targets, value lost) is tested in the repo's checks. The torch code (`model.py`, `train.py`, `probs.py`, `export.py`) runs only on the RTX 3080 machine and is only syntax-checked in the repo, like `llm_llamadart`. Prompts come finished from the position files (#78); Python never builds one.

**Tech Stack:** Python 3.12, uv, PyTorch 2.15.0, Transformers 5.27.1, PEFT 0.22.0, flash-linear-attention 0.6.1 (the versions of `docs/training/windows-rtx-3080.md`); llama.cpp for GGUF; Dart for `llm_llamadart/bin/probs.dart`.

**Spec:** `docs/superpowers/specs/2026-12-13-train-small-model-design.md`, sections "3. Training", "5. Measuring", "6. Export and app", "Testing".

Tasks 1–4 are factory issues: #86, #87, #88 and #89. Task 1 first; 2 needs 1; 3 and 4 need 1 and 2. Task 5 is the owner's, on the RTX 3080 machine.

## Global Constraints

- Seeds: training below 9,000,000; choosing 9,000,000–9,499,999; final 9,500,000–9,999,999. Python refuses a file whose seeds are outside the range for its use.
- Target: softmax over the legal moves' values, `exp(value / T)`, `T` in points. Comparison target: all weight on the best move.
- Values `raw` or `cautious` (each move's value minus 2 × its standard error; the base move's error is 0). Training uses `cautious` (spec, Teacher check in #92); `raw` stays for a later try, so both must work.
- Loss: cross-entropy between the target and the model's probabilities of the legal letters, renormalised over those letters, at the answer position, exactly as `LlamadartClient` reads them: the first token of each letter `A`, `B`, … after the chat template with thinking off.
- Starting settings: LoRA on all linear layers, rank 32, alpha 32, batch 32, one pass, cosine schedule, 3% warm-up, bf16 (no 4-bit). Learning rates 1e-4, 3e-4, 1e-3; `T` 1, 2, 4.
- Short prompt (no system message) unless `--rules yes`.
- Value lost = the Teacher's highest raw value minus the raw value of the move played, the same definition and line format as `valueLostLine` in Dart (#79).
- No general chat data. Generated data, adapters and models are not checked in.

## Review Focus

1. A chat template that differs between Transformers and llama.cpp (an empty thinking block, a missing system message) would make training and play disagree silently. Task 2's comparison is the guard; its tool is tested.
2. Training data from the choosing or final range would make every later number worthless. Task 1 refuses it; tested.
3. A letter whose first token is shared with another letter, or a letter count above the legal moves, would mislabel answers. Task 2 asserts the letter tokens are distinct; Task 1 asserts `letters` and `values` hold the same moves.
4. Cautious values must leave the base move alone and lower uncertain ones; a sign error would invert the caution. Tested in Task 1.
5. A run must record what it used (settings, file checksums, commit) or its numbers can't be repeated (spec goal 5). Task 3 writes `run.json`.

---

### Task 1: Positions, targets and value lost in plain Python — #86

**Files:**
- Create: `train/gin_train/__init__.py`, `train/gin_train/data.py`, `train/tests/data_test.py`, `train/README.md`
- Modify: `tool/check.sh` (runs the Python tests and a syntax check of `train/`), `.gitignore` (`train/.venv/`, `__pycache__/`)

**Interfaces:**
- Produces, in `gin_train/data.py`, standard library only:
  - `Position`: a dataclass with `seed: int`, `phase: str`, `legal: list[str]`, `letters: list[str]`, `values: dict[str, float]`, `std_errors: dict[str, float]`, `system: str`, `user: str`.
  - `read_positions(path: str, use: str) -> list[Position]`, `use` one of `train`, `choose`, `final`. Raises `ValueError` naming the line for a seed outside the range of `use`, a line without `values` or `letters`, or `letters` that are not exactly the keys of `values`.
  - `move_values(p: Position, values: str) -> list[float]`: in letter order; `values` is `raw` or `cautious` (value − 2 × std error).
  - `target(p: Position, *, temperature: float, kind: str = 'values', values: str = 'raw') -> list[float]`: in letter order, sums to 1. `kind='best'` puts 1 on the highest of `move_values` (the first in letter order on a tie).
  - `value_lost(p: Position, letter: int) -> float`: highest raw value minus the raw value of `p.letters[letter]`.
  - `decision_kind(p: Position) -> str`: `knock or gin` if any legal id starts with `knock`, `gin` or `big gin`; else `draw` in the `upcard` and `draw` phases; else `discard`.
  - `value_lost_line(player: str, lost: list[tuple[str, float]]) -> str`: the format of Dart's `valueLostLine`.

- [ ] **Step 1: Write the failing tests** in `train/tests/data_test.py` (`unittest`):
  - `clear best`: values `{a: 10, b: -20}`, `T` 2: target of `a` above 0.9999.
  - `near tie`: values `{a: 1.0, b: 0.5, c: -30}`, `T` 2: `a` and `b` within 0.25 of each other, `c` below 0.001.
  - `temperature`: the same position with `T` 4 has a flatter target than with `T` 1.
  - `cautious`: values `{a: 5, b: 6}`, errors `{a: 0, b: 1}` (a is the base move): raw best is `b`, cautious best is `a`; `move_values(..., 'cautious')` is `[5, 4]` in that letter order.
  - `best only`: `kind='best'` is one-hot on the highest; a tie goes to the first letter.
  - `letter order`: with `letters` `[b, a]` the target's first entry belongs to `b`.
  - `value lost`: `{a: 3, b: -1.5}`: playing `b` loses 4.5, `a` loses 0; `value_lost_line('x', [('draw', 1), ('draw', 2), ('knock or gin', 6)])` is `x: value lost 3.00 over 3 positions | draw 1.50 (2) | knock or gin 6.00 (1)`.
  - `kinds`: `upcard` with `pass`, `take upcard 5♣` is `draw`; `discard` with two discards is `discard`; with `knock, discarding 5♣` or `big gin`, `knock or gin`.
  - `ranges`: a file with seed 9,000,000 is refused for `train`; seed 8,999,999 for `choose`; seed 9,500,000 for `choose`; seed 9,499,999 for `final`. A line without `values`, and one whose `letters` miss a move of `values`, are refused with the line number in the message.
- [ ] **Step 2: Run them and see them fail:** `python3 -B -m unittest discover -s train/tests -p '*_test.py' -t train`
- [ ] **Step 3: Implement `data.py`.** Subtract the maximum before `exp`.
- [ ] **Step 4: Hook into the checks.** `tool/check.sh` runs, when `train/` exists, `python3 -B -m unittest discover -s train/tests -p '*_test.py' -t train` and a syntax check of every `train/**/*.py` with `ast.parse` (it writes nothing, and works without torch). `train/README.md`: what `train/` is, how to run its tests.
- [ ] **Step 5: Run the checks:** `bash tool/check.sh` passes.
- [ ] **Step 6: Commit** with `Add targets and value lost in Python for training`

### Task 2: Letter probabilities in Python and from the GGUF, compared — #87

**Files:**
- Create: `train/pyproject.toml`, `train/gin_train/model.py`, `train/probs.py`, `train/compare_probs.py`, `train/tests/compare_probs_test.py`, `llm_llamadart/bin/probs.dart`
- Modify: `train/README.md`, `llm_llamadart/README.md`

**Interfaces:**
- Consumes: `read_positions` (Task 1); the prompted lines of #78; `actionFromId` (#77); `LlamadartClient` in score mode.
- Produces:
  - `train/pyproject.toml`: Python 3.12, the pinned versions above, run with `uv run`.
  - `gin_train/model.py`: `load(base: str, adapter: str | None) -> (model, tokenizer)` in bf16 on the GPU if present; `prompt_ids(tokenizer, p: Position, with_rules: bool) -> list[int]` from `apply_chat_template` with a system message only when `with_rules` and `p.system`, `add_generation_prompt=True`, `enable_thinking=False`; `letter_ids(tokenizer, n: int) -> list[int]`, the first token of `A`… encoded without special tokens, asserting they differ; `letter_log_probs(model, batch: list[list[int]], counts: list[int]) -> list[torch.Tensor]`, left-padded, `logits_to_keep=1`, log-softmax over each position's own letters.
  - `probs.py --base <hf id or dir> [--adapter dir] --positions f.jsonl --use train|choose|final --rules yes|no --count 100 --out f.jsonl`: one line per position, `{"seed", "letters", "probabilities"}` (in letter order).
  - `llm_llamadart/bin/probs.dart --model <gguf> --positions f.jsonl --rules yes|no --count 100 --out f.jsonl`: the same lines from `LlamadartClient` in score mode, with `Prompt(system: rules ? line['system'] : '', user: line['user'], order: letters as actions)`.
  - `compare_probs.py a.jsonl b.jsonl [--tolerance 0.01]`: pairs lines by position, prints the largest difference and how many lines exceed the tolerance; exit 0 if none, 1 if some, 2 if the files hold different positions or letters.

- [ ] **Step 1: Write the failing tests** in `train/tests/compare_probs_test.py` (standard library; run the script with `subprocess`):
  - two files differing by at most 0.004: exit 0, output names the largest difference `0.004`;
  - one probability off by 0.02: exit 1, output names that position's seed;
  - different letters for the same seed, or a seed missing in one file: exit 2.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement** the five files. `compare_probs.py` uses the standard library only. The torch files are syntax-checked by the repo's checks only.
- [ ] **Step 4: README sections:** in `train/README.md`, how to run the comparison on the RTX 3080 machine (Task 5, step 2); in `llm_llamadart/README.md`, `probs.dart`.
- [ ] **Step 5: Run the checks:** `bash tool/check.sh` passes.
- [ ] **Step 6: Commit** with `Compare letter probabilities between Python and llamadart`

### Task 3: The training script — #88

**Files:**
- Create: `train/train.py`
- Modify: `train/README.md`

**Interfaces:**
- Consumes: Tasks 1 and 2.
- Produces: `train.py --train f.jsonl --choose f.jsonl --out dir [--base Qwen/Qwen3.5-0.8B] [--lr 3e-4] [--temperature 2] [--target values|best] [--values raw|cautious] [--rules no|yes] [--batch 32] [--rank 32] [--alpha 32] [--epochs 1] [--warmup 0.03] [--limit N] [--seed 1]`. Writes to `--out`: the adapter, and `run.json` with every argument, the SHA-256 of both files, `git rev-parse HEAD`, positions per second, the training loss at each tenth of the run, and the results on the choosing positions: mean loss against the target, and the model's value lost by kind (the `value_lost_line` text and the numbers). Prints the same at the end.

- [ ] **Step 1: Implement.** `--train` read with `use='train'`, `--choose` with `use='choose'`. Positions shuffled with `--seed` before batching (a game's positions sit together in the files); `--limit` keeps the first N after the shuffle. LoRA with `target_modules='all-linear'`, AdamW, `get_cosine_schedule_with_warmup`. Loss `-(target * log_probs).sum()` averaged over the batch. With `--limit` and more than one epoch it also reports how often the model's top letter is the target's top letter on the training positions (the "learns 100 positions" check).
- [ ] **Step 2: README:** the commands of Task 5 and what `run.json` holds.
- [ ] **Step 3: Test the arguments without torch:** `train.py` parses its arguments and reads both files before it imports torch. `train/tests/train_args_test.py` runs it with `subprocess`: `--help` names every option; a `--train` file with seed 9,000,000 fails with the line number; `--target nope` exits 2. `bash tool/check.sh` passes.
- [ ] **Step 4: Commit** with `Add the training script`

### Task 4: Merge and export to GGUF — #89

**Files:**
- Create: `train/export.py`
- Modify: `train/README.md`

**Interfaces:**
- Consumes: `load` (Task 2).
- Produces: `export.py --base <hf id> [--adapter dir] --out dir`: loads the base in float32, merges the adapter if given (rounding in bf16 would add error), saves the merged model and tokenizer in bf16. Without `--adapter` it saves the base as it is, for the comparison of Task 5.

- [ ] **Step 1: Implement.**
- [ ] **Step 2: README:** converting `--out` with llama.cpp's `convert_hf_to_gguf.py --outtype f16`, then `llama-quantize` to `Q4_K_M` and `Q8_0`; pin the llama.cpp release that matches the one inside llamadart's native runtime (look it up and name it). Then: measure value lost of the F16 and the Q4_K_M file with `llm_llamadart/bin/value_lost.dart` (#79); if Q4_K_M loses more than 5% more, use Q8_0 (spec, "6. Export and app").
- [ ] **Step 3: Test the arguments without torch:** `export.py --help` names `--base`, `--adapter`, `--out`; without `--out` it exits 2 (`train/tests/export_args_test.py`). `bash tool/check.sh` passes.
- [ ] **Step 4: Commit** with `Merge the adapter and export it as GGUF`

---

### Task 5: First runs, by hand (the owner, on the RTX 3080 machine)

**Files:**
- Create: `docs/training/2026-12-first-training.md`

Needs Task 4 of the step 2 plan: `train-20k.prompted.jsonl` and `choose.prompted.jsonl`.

- [ ] **Step 1: Speed test** from `docs/training/windows-rtx-3080.md`. Its numbers decide how long the comparison takes.
- [ ] **Step 2: Same numbers on both sides.** `export.py --base Qwen/Qwen3.5-0.8B --out base`, convert to F16 GGUF, then `probs.py` (Python) and `probs.dart` (llamadart, on the PC) on 100 choosing positions, both with `--rules no`; `compare_probs.py` must exit 0. If not, stop: the templates differ.
- [ ] **Step 3: Learns 100 positions:** `train.py --limit 100 --epochs 20`: the top letters must match almost always. If not, something is broken.
- [ ] **Step 4: The comparison on 20,000 positions,** each judged by value lost on the choosing positions:
  1. learning rate 1e-4, 3e-4, 1e-3 × `T` 1, 2, 4 (9 runs), values of all moves;
  2. the winner against `--target best`;
  3. the winner with `--rules yes`. If leaving the rules out costs more than 2% more value lost, the owner decides between strength, speed and another base model.
- [ ] **Step 5: Write the results file:** each run's `run.json` numbers, the speed test, the comparison of step 2, and the chosen settings. Commit it.

## After this step

The full run (50,000 positions and up, stop rules), the rounds on the model's own games, and the final measurement get the step 4 plan.
