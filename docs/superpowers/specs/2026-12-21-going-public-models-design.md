# Going public: repo, models and dataset

Approved approach: 2026-12-21, in brainstorming with the owner. Extends the 2026-12-14 going-public
decisions (MIT licence, name "Gin Rummy vs Local AI", the owner flips visibility).

## Why

The repo goes public for three audiences: friends trying the experiment, a portfolio piece, and
strangers. The owner wants strangers to be able to do **both**: play against the trained models, and
rebuild them or beat them with their own training run. So the models and the data they learned from
are published alongside the code.

## Goals

- The GitHub repo `dennis-brutski/gin-rummy-vs-llm` is public, with no secret or private data in its
  history.
- Three Hugging Face repos under the owner's account `dennis-brutski`, each with an honest card:
  1. **The fine-tuned Qwen** (`c200k-meld`): Qwen3.5 0.8B trained on 200k Teacher moves.
  2. **The MLP** (`E2`): the small network the app's Neural bot plays with.
  3. **The dataset**: the labelled positions both learned from, plus the real-hand values.
- The app lists the fine-tuned Qwen as a built-in model, downloaded with one tap.
- The README explains what was published and links to it.

## Non-goals

- No reusable publish script (approach B below): written only once a second model version exists.
- No Play Store release (paused since 2026-12-14; its open points stay open).
- No new training, no new evaluation runs: the cards quote results already measured.
- No publishing of intermediate files (prompted text, network input files, run logs): the repo's
  tools rebuild them from the published positions.

## Anti-goals

- Overselling. The cards say plainly that the fine-tuned LLM loses to the Teacher and is no better
  than the small MLP, which plays about as well and much faster (the two are level within the noise:
  ruled after the final review, 2026-12-22).
- A Hugging Face token anywhere in the repo, the sandbox or a script. The owner uploads with their own
  login.
- Breaking the app for players if a Hugging Face file changes: the app entry is pinned to a commit
  and a SHA-256, like the existing entries.

## Approaches

- **A. Prepare here, upload by hand (chosen).** Claude writes the cards, a small script that converts
  the data to Parquet, and runs the secret scan. The owner uploads with `hf upload` and flips the
  repo public. The app entry goes to the factory once the model's Hugging Face commit exists. Least
  code; no token outside the owner's own shell.
- **B. A reusable publish script in `train/`** that converts, writes cards and uploads. Pays off only
  with regular new versions; the next one depends on beating the Teacher, so it is deferred.
- **C. GitHub Releases instead of Hugging Face.** Rejected: the app's downloads, the add-model path and
  dataset tooling all expect Hugging Face.

## What is decided

### Licence and names

- One licence for everything: **MIT**, as the repo. Models built on Qwen3.5 must also respect Qwen's
  own licence (expected Apache-2.0); the card names the base model and its licence. **Verify the
  base model's licence on its official Hugging Face card before upload.**
- Hugging Face repos (owner's account):
  - `dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf`, the model
  - `dennis-brutski/gin-rummy-mlp`, the model
  - `dennis-brutski/gin-rummy-teacher-positions`, the dataset

### 1. Fine-tuned Qwen (`c200k-meld`)

- Files: `train/c200k-meld-Q4_K_M.gguf` (535 MB, SHA-256 `f19ac9ef…fb1f49`) and
  `train/c200k-meld-Q8_0.gguf` (812 MB, SHA-256 `cdd18931…964c2`). Upload names:
  `gin-rummy-qwen3.5-0.8b-Q4_K_M.gguf` and `…-Q8_0.gguf`.
- Card (README.md with Hugging Face metadata: `base_model: Qwen/Qwen3.5-0.8B`, `license: mit`, tags
  `gguf`, `gin-rummy`, `card-game`):
  - What it is: Qwen3.5 0.8B fine-tuned to pick gin rummy moves, trained on the 200k "teacher-160"
    positions with the meld rule (see the dataset).
  - How it is played: **score mode** with the short prompt (prompt version `v2-short`, no rules text):
    no text is generated; the move with the highest next-token score among the legal moves is
    played. Point to `llm/` for the prompt and `llm_llamadart/README.md` for `bin/match.dart
    --mode score --rules no`.
  - Results already measured: 70.0% [65.3–74.3] vs Greedy (400 games); 41.3% vs the 160-deal Teacher
    (300 games). Untrained Qwen3.5 0.8B: 0/100 vs Greedy. Mark the MLP as about as strong and much faster.
  - Training: how it was trained (Unsloth/LoRA on the RTX 3080 PC, as in `docs/training/`), with
    links to the docs, not a re-telling.
  - Limits: plays only through the score mode and the repo's prompt; not a chat model.

### 2. MLP (`E2`)

- Files: `app/assets/net/neural-bot.bin` (the app's `GNN1` binary format) and `train/net-e2.json`
  (the training script's JSON, 14.6 MB). Upload names: `gin-rummy-mlp.bin`, `gin-rummy-mlp.json`.
- Card: inputs and outputs (640 inputs → 512 → 512 → 160 moves; point to `engine/lib/src/net_*`
  and `train/net/` for the encoding), how it was trained (softmax of Teacher values, suit swaps,
  500k positions; confirm the exact training mix from `train/runs/net-e2.sh` before writing it),
  results: 57.7% vs Careful (10,000 games); E2 has no Teacher match of its own, so the card says its predecessor E won 45.7% over 300 games (builder's call, no new run); answers in about a millisecond.
  How to load it: the engine's `NetPlayer` / `NetWeights`.
- The app already ships these weights; the Hugging Face repo is for people outside the app.

### 3. Dataset (`gin-rummy-teacher-positions`)

- Two configs (Hugging Face "subsets") and a test split, all **Parquet**:
  - `teacher-160`: `train/train-200k-meld.jsonl`, 200k positions, Teacher values at 160 deals with
    the meld rule (what the Qwen learned from).
  - `teacher-640`: `train/train-500k-part0.jsonl` … `part5.jsonl`, 300k positions at 640 deals,
    **plus** from `train/cheat-part0…5.jsonl` the columns `real_hand_values`,
    `real_hand_std_errors` and `real_hand_best` (each move's value with the opponent's real hand
    known, 160 deals; renamed from `cheat_values`, `cheat_std_errors`, `cheat`). Join on (`seed`, `hand_no`, number of
    `history` moves): the cheat files were written in shards, so their order may differ. The
    conversion fails if any position lacks its real-hand row or a key is not unique.
  - Test split: `train/choose-meld.jsonl`, 2,000 held-out positions (the "value lost" measure).
- Columns are the position line as the engine writes it (`seed`, `hand_no`, `dealer`, `turn`,
  `phase`, `hands`, `stock`, `discard_pile`, `scores`, `hands_won`, `history`, `taken_this_turn`,
  `legal`, `teacher`, `values`, `std_errors`, `greedy`), cards as text ("10♥"). `values` and
  `std_errors` (maps by move id) become lists aligned with `legal`, since Parquet has no
  free-form maps.
- Card: what a row is, what the values mean (average points of the hand for the player to move),
  how they were made (the Teacher: Careful-rule playouts over imagined deals), the real-hand
  columns and why they are interesting (the Teacher loses 2.64 points per decision against them;
  knock timing is ~39% of it), seed ranges, licence, and how to rebuild prompts and network inputs
  with the repo's tools (`llm` prompts command, `engine/bin/net_data.dart`).
- The real-hand figures (2.64 points per decision, knock timing ~39%) exist only in conversation
  so far. A short results doc, `docs/training/2026-12-real-hand-values.md` (the per-decision
  breakdown, plus nets C and K as the attempts to learn from these values), is committed first so
  the card can link to it (builder's call).
- A script `train/to_parquet.py` does the conversion (needs `pyarrow`, add it to the training
  venv's requirements) with one small self-check. Output goes to `train/hf/` (git-ignored).

### 4. App: built-in entry

- A factory issue, written after the Q4_K_M file is on Hugging Face and its commit hash is known.
- A third `ModelInfo` in `modelCatalog` (`app/lib/src/models/model_catalog.dart`), shaped like the
  Qwen3.5 0.8B entry: `id: 'gin-qwen3.5-0.8b'`, label "Gin Qwen 0.8B", `uri` pinned to the commit,
  `approxMb: 535`, `sha256` of the Q4_K_M file, `mode: AnswerMode.score`, `withRules: false`.
  Description along the lines of "Qwen3.5 0.8B trained on 200,000 Teacher moves. Plays without
  reasons; about as strong as the Neural bot, but slower." Plus the catalog test.

### 5. E2's recipe on master (owner, 2026-12-21)

The cards must be able to say "rebuild it with this command". Today three pieces exist only on the
spike branch `experiment/guess-hand` or nowhere:

- `--swap-suits` in `train/net/train_net.py` (commit 664f7cb), which E2 was trained with;
- `engine/bin/cheat_values.dart` (21f47b1) and the `TeacherPlayer.opponentHand` field it needs,
  which produced the real-hand columns;
- the training mix of E2 (`net-train-mix-c.jsonl` plus parts 4-5): the 200k "teacher-160" positions
  with their standard errors halved, plus the 300k "teacher-640" ones. No committed tool or record
  builds it.

Bring exactly these onto master (cherry-pick or re-make, with tests), plus a documented, committed
way to build E2's mix from the published dataset (an option or a small script, and the command in
`train/README.md`). Nothing else from the spike branch. One factory issue or a small PR, before the
flip.

### 6. Repo

- Everything that becomes visible is checked, not only master (owner, 2026-12-21):
  - the secret scan runs over **all refs**: every branch and every `refs/pull/*` (pull-request
    refs cannot be deleted later);
  - remote branches already merged into master are deleted (tidier for visitors; their commits stay
    reachable through the PR refs);
  - issue and pull-request text (bodies and comments, factory ones included) is skimmed for private
    details (emails, home paths, tokens), since scanners don't read it.
- Secret scan over the full history (gitleaks or trufflehog, run where it can be installed; neither
  is installed on this PC today). Already checked by hand: every commit uses the GitHub noreply
  address; pack size 1.7 MB; training data, GGUFs and phone data are git-ignored.
- Check tracked files for private details before the flip (e.g. `AGENTS.md`, docs mentioning the
  owner's machines). `CLAUDE.local.md` is untracked and stays so.
- README: a "Models and data" section linking the three Hugging Face repos with one line each, and
  the results table.

### Order

1. Spec (this file), then the plan.
2. E2's recipe on master (section 5) and the real-hand results doc.
3. Secret scan over all refs, tracked-file and issue-text check, merged branches deleted; fix
   anything found.
4. Cards and Parquet conversion, prepared in `train/hf/<repo>/`.
5. Owner uploads the three repos with `hf upload` (commands written out in the plan).
6. Factory issue for the app entry, with the real commit hash and SHA-256.
7. README section; owner flips the GitHub repo to public.

## Left to the builder

- Card wording and layout within the content listed above.
- Parquet details: row-group size, compression, how list columns are typed.
- Which secret scanner, and how to run it outside the sandbox if needed.
