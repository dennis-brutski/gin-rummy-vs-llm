# Going public: repo, models and dataset — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make the repo public and publish the fine-tuned Qwen, the MLP and the labelled dataset on Hugging Face, so others can play, rebuild and beat the models.

**Architecture:** Code first, on one branch off master: the real-hand tool, suit swaps, E2's data recipe, the Parquet conversion, the cards and a results doc (Tasks 1–5, one PR). Then checks that need the owner (Task 6), uploads by the owner (Task 7), the app entry as a factory issue (Task 8), and the README and the visibility switch (Task 9).

**Tech Stack:** Dart (engine), Python 3.12 (standard library for tested code; torch and pyarrow only in scripts), Hugging Face `hf` CLI, gitleaks, `gh`.

**Spec:** `docs/superpowers/specs/2026-12-21-going-public-models-design.md`

## Global Constraints

- Licence for everything: MIT, "Copyright (c) 2026 Dennis Brutski". Model cards also name the base model `Qwen/Qwen3.5-0.8B` and its licence, checked on its official Hugging Face card before upload.
- Hugging Face account `dennis-brutski`; repos `gin-rummy-qwen3.5-0.8b-gguf`, `gin-rummy-mlp`, dataset `gin-rummy-teacher-positions`.
- No Hugging Face token in the repo, the sandbox or any script: the owner uploads from their own shell.
- Cards quote only results already measured; they say plainly that the fine-tuned LLM is weaker than the bots and the MLP is stronger and faster.
- Commits in this repo end with `Assisted-by: Claude Code (Claude Opus 5.5)`; never commit on master; stage files by name.
- Training data, GGUFs and Hugging Face upload folders stay git-ignored (`/train/*.jsonl`, `/train/*.gguf`, new: `/train/hf/`).
- Nothing else from `experiment/guess-hand` comes to master than what Tasks 1–2 name.

## Review Focus

1. A real-hand row missing or duplicated for a position: the conversion must stop with the key, not write a dataset with gaps or mixed rows (test in Task 4).
2. `values` maps whose keys are not exactly the `legal` ids: the list columns must line up with `legal`, or the conversion stops (test in Task 4).
3. The Q4_K_M file the app pins must be the uploaded one: SHA-256 read back from Hugging Face before the factory issue (Task 8, step 2).
4. Private text outside git history (issue and PR bodies and comments) going public with the flip (Task 6, step 4).
5. A `refs/pull/*` commit holding a secret that branch deletion can't remove (Task 6, step 2 scans a mirror clone with all refs).

---

Setup for Tasks 1–5: `git switch master && git pull && git switch -c release/going-public`. Engine tests: `FLUTTER_ROOT=/home/dennis/git/flutter bash tool/check.sh test engine/test/<file>.dart`. Python tests: `python3 -B -m unittest discover -s train/tests -p '<file>' -t train`.

### Task 1: The Teacher can play against a known opponent hand, and `cheat_values` uses it

**Files:**
- Modify: `engine/lib/src/bots/teacher_player.dart` (constructor and `_resultsPerDeal`)
- Create: `engine/bin/src/cheat_values_command.dart`, `engine/bin/cheat_values.dart`
- Create: `train/net/cheat_sums.py` (from commit 21f47b1, unchanged)
- Test: `engine/test/teacher_test.dart`, `engine/test/cheat_values_test.dart`

**Interfaces:**
- Produces: `TeacherPlayer({required int seed, int deals = 160, double margin = 2, TeacherGoal goal, CarefulOptions options, List<Card>? opponentHand})`. With `opponentHand`, every deal uses those cards for the opponent; the stock is still shuffled from the rest.
- Produces: `Future<int> cheatValuesCommand(List<String> args, IOSink out, IOSink err)`, args `--in <labels.jsonl> --deals <n> [--step <k> --offset <i>]`. For every `step`th line from `offset` it writes the label line plus `cheat` (action id), `cheat_values` and `cheat_std_errors` (maps by action id), the Teacher seeded with the line's `seed`. Exit 64 on bad args, as `labelCommand` does.

- [ ] **Step 1: Write the failing tests.** In `teacher_test.dart`, inside the group `when only the 9♣ gives the opponent gin`, add `test('with the opponent\'s real hand, discarding the 9♣ costs the 25 every time')`: give `opponentHand` the hand that wants the 9♣; expect the value of discarding 9♣ to be at most −25 (the opponent goes gin in every deal), and with a hand that does not want it, above −25. Add `test('an opponent hand that shares a card with yours is an error')`: expect `ArgumentError`. In `cheat_values_test.dart`: write 3 label lines (use `positionLine` and `labelCommand` as `label_test.dart` does) to a temp file, run `cheatValuesCommand(['--in', f, '--deals', '4'], ...)`; expect exit 0, 3 output lines, each with the input's keys unchanged plus `cheat` in `legal` and `cheat_values` keys equal to `legal`.
- [ ] **Step 2: Run them and see them fail** (no `opponentHand` parameter, no command).
- [ ] **Step 3: Implement.** `opponentHand` becomes a constructor parameter (not the spike's mutable field), checked against the view's hand at `decideNow` (overlap → `ArgumentError`), converted with `cardsToBits` and used in place of `imagineHand` as in commit 21f47b1. `cheat_values.dart` is the thin `main` that calls the command, like `bin/label.dart`. Copy `train/net/cheat_sums.py` from 21f47b1.
- [ ] **Step 4: Run both test files and `dart analyze --fatal-infos` in engine; all pass.**
- [ ] **Step 5: Commit** "Teacher: play out against a known opponent hand; cheat_values labels with it".

### Task 2: Suit swaps in `train_net.py`

**Files:**
- Modify: `train/net/train_net.py` (cherry-pick of 664f7cb)

**Interfaces:**
- Produces: `train_net.py --swap-suits` (each batch's positions get a random one of the 24 suit orders) and `suit_swaps() -> (inputs, outputs)` index tensors.

- [ ] **Step 1: `git cherry-pick 664f7cb`.** It touches only `train_net.py`; resolve any conflict in favour of master's other options.
- [ ] **Step 2: Check it by hand (torch file; the repo's checks only parse it):** `cd train && .venv/bin/python -c "import sys; sys.path.insert(0,'net'); import train_net as t; i,o=t.suit_swaps(); assert i.shape[0]==24 and (i[0]==__import__('torch').arange(i.shape[1])).all(); print('ok')"`. Expected: `ok` (order 0 is the identity).
- [ ] **Step 3: Commit** (the cherry-pick's own message, trailer kept).

### Task 3: E2's training data, rebuildable

**Files:**
- Create: `train/net/halve_errors.py` (standard library only)
- Modify: `train/README.md` (new section "Rebuilding the Neural bot's network (E2)")
- Test: `train/tests/halve_errors_test.py`

**Interfaces:**
- Consumes: network data lines from `engine/bin/net_data.dart` (`{"i","f","a","v","se"}`).
- Produces: `halve_errors(line: dict) -> dict` (same line, every `se` halved) and `python net/halve_errors.py <in> <out>`.

- [ ] **Step 1: Write the failing test** `test_halves_every_error_and_keeps_the_rest`: `halve_errors({"i":[1],"f":[1.0],"a":[3,7],"v":[2.0,-1.0],"se":[0.0,2.5]})` equals the same dict with `"se":[0.0,1.25]`; and `test_script_writes_one_line_per_line` on a 2-line temp file.
- [ ] **Step 2: Run it; it fails** (no module).
- [ ] **Step 3: Implement** `halve_errors.py`.
- [ ] **Step 4: Run it; it passes.**
- [ ] **Step 5: Write the README section** with the exact recipe found in `train/runs/net-e2.sh` and checked line by line on 2026-12-21: from the published dataset (or the label files),
  1. `net_data.dart` on teacher-640 parts 0–3 → `net-train-new-200k.jsonl`;
  2. `net_data.dart` on teacher-160 → `net-train-200k-meld.jsonl`, then `halve_errors.py` on it (the 160-deal errors are about twice the 640-deal ones);
  3. `net_data.dart` on parts 4 and 5;
  4. concatenate in that order (new 200k, halved 200k, part 4, part 5) = 500,000 lines;
  5. `train_net.py --train <that> --choose net-choose-meld.jsonl --out net-e2.json --epochs 80 --swap-suits`;
  6. `net/export_bin.py` for the app's `GNN1` file.
- [ ] **Step 6: Commit** "E2's data recipe: halve_errors.py and the rebuild steps".

### Task 4: Dataset conversion to Parquet

**Files:**
- Create: `train/dataset_rows.py` (standard library: joining and reshaping), `train/to_parquet.py` (pyarrow: writing)
- Modify: `train/pyproject.toml` (add `pyarrow`), `.gitignore` (add `/train/hf/`)
- Test: `train/tests/dataset_rows_test.py`

**Interfaces:**
- Produces: `row(line: dict) -> dict`: the position line with `values` and `std_errors` turned into lists aligned with `legal`; raises `ValueError` naming the seed if the map keys are not exactly `legal`.
- Produces: `join_real_hand(lines: Iterable[dict], real: Iterable[dict]) -> Iterator[dict]`: adds `real_hand_values`, `real_hand_std_errors` (lists aligned with `legal`) and `real_hand_best` from `cheat_values`, `cheat_std_errors`, `cheat`, keyed on (`seed`, `hand_no`, `len(history)`); `ValueError` naming the key on a missing, extra or duplicate key.
- Produces: `python to_parquet.py` writing `train/hf/gin-rummy-teacher-positions/` with `teacher-160/train.parquet` (from `train-200k-meld.jsonl`), `teacher-640/train.parquet` (from `train-500k-part0..5.jsonl` joined with `cheat-part0..5.jsonl`) and `test.parquet` (from `choose-meld.jsonl`), and printing row counts 200000 / 300000 / 2000.

- [ ] **Step 1: Write the failing tests:** `test_row_aligns_values_with_legal` (legal `["draw stock","take discard 5♥"]`, values `{"take discard 5♥":3.0,"draw stock":-1.5}` → `[-1.5, 3.0]`); `test_row_rejects_values_for_other_moves`; `test_join_adds_real_hand_columns_in_any_order` (two positions, real rows in reverse order); `test_join_stops_on_a_missing_row`; `test_join_stops_on_a_duplicate_key`. Cards stay as text ("10♥").
- [ ] **Step 2: Run them; they fail.**
- [ ] **Step 3: Implement** `dataset_rows.py`, then `to_parquet.py` on top (row groups and compression are the builder's choice; zstd suggested).
- [ ] **Step 4: Run the tests; they pass.**
- [ ] **Step 5: Run the conversion** (`cd train && uv sync && uv run python to_parquet.py`; pyarrow needs the network, so outside the sandbox if blocked). Expected: the three counts above and no error.
- [ ] **Step 6: Commit** "Dataset: Parquet conversion with the real-hand columns".

### Task 5: Cards and the real-hand results doc

**Files:**
- Create: `docs/training/2026-12-real-hand-values.md`
- Create: `train/cards/gin-rummy-qwen3.5-0.8b-gguf.md`, `train/cards/gin-rummy-mlp.md`, `train/cards/gin-rummy-teacher-positions.md` (committed sources; Task 7 copies them as `README.md`)

- [ ] **Step 1: Results doc:** the cheat diagnostic on part 5 (50,000 positions, 160 deals: 2.64 points lost per decision; share by decision kind: discard 41.5%, knock or not 38.6%, knock card 9.3%, draw 8.8%, upcard 1.7%; 2,851 eager knocks at 16.6 points, 44% undercut by the real hand), and nets C (53.6% vs Careful, 42.7% vs Teacher) and K (58.4% vs Careful, 45.2% over 1,000 games vs Teacher). Re-run `python net/cheat_sums.py cheat-part5.jsonl` and quote its output rather than these numbers if they differ.
- [ ] **Step 2: Qwen card**, with the metadata block `license: mit`, `base_model: Qwen/Qwen3.5-0.8B`, `tags: [gguf, gin-rummy, card-game]`, and the content the spec lists in section 1 (score mode, `v2-short`, 70.0% [65.3–74.3] vs Greedy over 400, 41.3% vs Teacher over 300, untrained 0/100, the MLP is stronger; links into the repo).
- [ ] **Step 3: MLP card**, content per spec section 2: 640 → 512 → 512 → 160, training recipe = link to the README section of Task 3, 57.7% vs Careful (10,000 games), "its predecessor E won 45.7% over 300 games against the Teacher", how to load it.
- [ ] **Step 4: Dataset card** with `configs:` metadata for `teacher-160` and `teacher-640` and the test split, the columns, what a value means, the real-hand columns with a link to the results doc, seed ranges, and how to rebuild prompts and network inputs.
- [ ] **Step 5: Commit** "Cards for the Hugging Face repos, and the real-hand results".
- [ ] **Step 6: Push the branch and open the PR** (Tasks 1–5) with the trailer; the owner merges.

### Task 6: Pre-flip checks (owner approves each irreversible action)

- [ ] **Step 1: Install gitleaks** into the scratchpad from its GitHub release (needs `github.com` and its download host; if the sandbox refuses, give the owner the `!` command).
- [ ] **Step 2: Scan everything that goes public:** `git clone --mirror https://github.com/dennis-brutski/gin-rummy-vs-llm.git <scratch>/mirror.git` (includes `refs/pull/*`), then `gitleaks git <scratch>/mirror.git --log-opts="--all" --report-path <scratch>/gitleaks.json`. Expected: no findings, or each finding shown to the owner.
- [ ] **Step 3: Merged branches:** list `git branch -r --merged origin/master` (minus `origin/master`, `origin/HEAD`); show the owner the list; on approval delete with `git push origin --delete <names>` as one plain command.
- [ ] **Step 4: Issue and PR text:** fetch bodies and comments with plain `gh api --paginate` calls (`repos/dennis-brutski/gin-rummy-vs-llm/issues?state=all&per_page=100`, `.../issues/comments?per_page=100`, `.../pulls/comments?per_page=100`) into scratchpad files; search them for email addresses other than the noreply one, `/home/`, and token shapes (`ghp_`, `github_pat_`, `hf_`, `sk-`); show hits to the owner.
- [ ] **Step 5: Tracked files:** search `git ls-files` content for the same patterns; read `AGENTS.md` and the docs that name the owner's machines; show anything private.
- [ ] **Step 6:** Fix what the owner wants fixed (a PR; issue text edited with `gh api -X PATCH`).

### Task 7: Uploads (the owner runs these)

- [ ] **Step 1:** Prepare `train/hf/gin-rummy-qwen3.5-0.8b-gguf/` (the two GGUFs under the spec's names + its card as `README.md`), `train/hf/gin-rummy-mlp/` (`gin-rummy-mlp.bin` from `app/assets/net/neural-bot.bin`, `gin-rummy-mlp.json` from `train/net-e2.json`, card), and copy the dataset card into the Task 4 folder. Print `sha256sum` of every file.
- [ ] **Step 2:** Check the Qwen3.5 0.8B licence on its official Hugging Face card; adjust the Qwen card if it is not Apache-2.0.
- [ ] **Step 3: Give the owner the commands:** `hf auth login`, then `hf upload dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf train/hf/gin-rummy-qwen3.5-0.8b-gguf .`, `hf upload dennis-brutski/gin-rummy-mlp train/hf/gin-rummy-mlp .`, `hf upload --repo-type dataset dennis-brutski/gin-rummy-teacher-positions train/hf/gin-rummy-teacher-positions .`.
- [ ] **Step 4:** After the upload, check each repo page loads, the dataset viewer shows both configs, and the file list matches.

### Task 8: App entry (factory issue)

- [ ] **Step 1:** Read the model repo's commit: `curl -s https://huggingface.co/api/models/dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf` → `sha`.
- [ ] **Step 2:** Download the Q4_K_M file from that commit and check its SHA-256 equals `f19ac9efaea9b49617c16cb62f7a45d1090fa636fb9756438c7a592270fb1f49`.
- [ ] **Step 3:** Write and create the issue: a third `ModelInfo` in `modelCatalog`, as spec section 4 (`id: 'gin-qwen3.5-0.8b'`, label "Gin Qwen 0.8B", `uri: 'hf://dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf@<sha>/gin-rummy-qwen3.5-0.8b-Q4_K_M.gguf'`, `approxMb: 535`, the SHA-256, `mode: AnswerMode.score`, `withRules: false`, description "Qwen3.5 0.8B trained on 200,000 Teacher moves. Plays without reasons; weaker than the Neural bot."), plus its catalog test. Label it only on the owner's approval.

### Task 9: README and the switch

- [ ] **Step 1:** README: a "Models and data" section after the opening: one line per Hugging Face repo with its link, and the results table (Qwen 70.0% vs Greedy / 41.3% vs Teacher; MLP 57.7% vs Careful; Teacher). Mention "Gin Qwen 0.8B" in the paragraph listing the app's models once Task 8 is merged. PR with the trailer.
- [ ] **Step 2:** The owner switches the GitHub repo to public (Settings → General → Danger zone). Then check the three Hugging Face cards' links into the repo resolve.
