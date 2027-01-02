# train/

Trains a small model (Qwen3.5 0.8B) on the Teacher's values, in Python. See
`docs/superpowers/specs/2026-12-13-train-small-model-design.md` and
`docs/superpowers/plans/2026-12-13-train-model-step-3.md`.

- `gin_train/data.py`: standard library only. Reads prompted position files
  (`read_positions`, refusing seeds outside the range of their use: `train`
  below 9,000,000, `choose` 9,000,000–9,499,999, `final` 9,500,000–9,999,999),
  builds the training target per position (`target`, from `raw` or `cautious`
  values), and measures value lost (`value_lost`, `decision_kind`,
  `value_lost_line`, the same text as Dart's `valueLostLine`).
- `gin_train/model.py` (torch): loads the model (`load`), builds a position's
  prompt tokens exactly as `LlamadartClient` does (`prompt_ids`: a system
  message only with `--rules yes` and a system text, thinking off), finds the
  letter tokens `A`, `B`, … (`letter_ids`) and the model's log-probabilities of
  each position's letters, renormalised over them (`letter_log_probs`).
- `train.py` (torch): LoRA training and its judgement on the choosing
  positions (see Training below).
- `probs.py` (torch): the model's letter probabilities for the first positions
  of a file. `compare_probs.py` (standard library): compares two such files.
- `gin_train/worksheet.py` (standard library): writes the best bot's hands as
  texts with a worksheet before each move (`read_hands`, `render`, `prompts`)
  and checks what a model wrote (`read_answer`). An answer ends with its move
  and a newline.
- `worksheets.py` (torch): trains a model on these texts and judges the moves it
  writes. `--check` tries every part with a tiny untrained model.
  Its files come from `engine/bin/record_worksheets.dart`, then
  `engine/bin/read_opponent.dart`, which adds what the opponent may want.
- `trial.py` (standard library): runs the whole reasoning trial, one `worksheets.py`
  or `train.py` run after the other, and goes on after a stop.
- `compare_worksheets.py` (standard library): prints how many points each run
  loses and the difference of each pair, from their `judged.jsonl` files
  (`gin_train/compare_runs.py`).
- `export.py` (torch): merges an adapter into the base model and saves it for
  the conversion to GGUF.
- `tests/`: `unittest` tests of the plain-Python code and of the scripts'
  arguments.

The repo's checks only check the syntax of the torch files.

## Setting up on the RTX 3080 machine

In the WSL Ubuntu of `docs/training/windows-rtx-3080.md`, with
[uv](https://docs.astral.sh/uv/) installed and this repository cloned:

```sh
cd train
uv sync
uv run python -c "import torch; print(torch.cuda.get_device_name())"
```

`uv sync` creates `train/.venv` with Python 3.12 and the versions pinned in
`pyproject.toml` (the Linux torch wheel brings its own CUDA). The last line
must name the RTX 3080. Every script below runs from `train/` with `uv run`.

## Same numbers on both sides

Python (Transformers) trains the model, llama.cpp (llamadart) plays it. If the
two build the prompt differently, training and play disagree and nothing
fails. So, before any training, the untrained model's letter probabilities for
100 choosing positions must agree within 0.01:

```sh
# 1. The base model as an unquantized (F16) GGUF (see "Export" for llama.cpp):
uv run export.py --base Qwen/Qwen3.5-0.8B --out base
python <llama.cpp>/convert_hf_to_gguf.py base --outtype f16 --outfile base-F16.gguf
# 2. Python:
uv run probs.py --base Qwen/Qwen3.5-0.8B --positions choose.prompted.jsonl \
  --use choose --rules no --count 100 --out python.jsonl
# 3. llamadart, on the same file:
(cd ../llm_llamadart && dart run bin/probs.dart --model base-F16.gguf \
  --positions ../train/choose.prompted.jsonl --rules no --count 100 \
  --out ../train/llamadart.jsonl)
# 4. Compare:
python3 compare_probs.py python.jsonl llamadart.jsonl
```

`probs.py` options: `--base` (Hugging Face id or directory), `--adapter` (a
LoRA adapter directory, optional), `--positions` (a prompted file), `--use`
(`train`, `choose` or `final`: the file's seeds must be in that range),
`--rules` (`yes` or `no`), `--count` (the first N positions, 100) and `--out`.
The model runs in float32: in bf16 the rounding alone moved probabilities by up
to 0.043 on 2026-12-13, against at most 0.0064 in float32.
Each output line is `{"seed": …, "letters": [...], "probabilities": [...]}`,
the probabilities in letter order.

`compare_probs.py a.jsonl b.jsonl [--tolerance 0.01]` pairs the lines by seed
and prints the largest difference and the positions above the tolerance:

```
positions 100  largest difference 0.0031
above 0.01: 0
```

It exits 0 when no position is above the tolerance, 1 when some are (their
seeds are listed), and 2 when the files do not hold the same seeds with the
same letters. Anything but 0: stop, the chat templates differ (an empty
thinking block or a missing system message on one side is the likeliest cause).

## Training

`train.py` trains the model with LoRA (all linear layers, no dropout, bf16) on
the letter probabilities of the Teacher's values, then judges it on the
positions for choosing:

```sh
uv run train.py --train train.jsonl [more.jsonl ...] --choose choose.jsonl --out dir
    [--base Qwen/Qwen3.5-0.8B] [--lr 3e-4] [--temperature 2] [--target values|best]
    [--values cautious|raw] [--rules no|yes] [--batch 32] [--micro-batch 8]
    [--rank 32] [--alpha 32] [--epochs 1] [--warmup 0.03] [--limit N] [--seed 1]
    [--save-every 200] [--resume]
```

`--micro-batch` (8) positions go through the model per pass, with gradient
checkpointing; a step adds up the gradients of `--batch / --micro-batch` passes
(`--batch` must be a multiple). With prompts of 800 tokens, 8 and 16 run equally
fast on the RTX 3080 (7.4 positions per second, about 45 minutes per 20,000
positions), and 8 needs less memory: 3.6 instead of 5.2 GB.

Within a step, the positions are sorted by prompt length (in tokens) before they
are split into passes. Each pass is padded to its longest prompt, so prompts of
similar length together waste less computation on padding. Which positions form
a step stays the same, and so do its gradients, apart from rounding.

`--train` takes one or more files; their positions are joined in the given order
before the shuffle. For example, the bot games together with the positions from
the model's own games:

```sh
uv run train.py --train bots.prompted.jsonl own-games.prompted.jsonl \
  --choose choose.prompted.jsonl --out runs/round-2
```

Every `--train` file must hold training seeds (below 9,000,000), `--choose`
choosing seeds (9,000,000–9,499,999); a wrong file stops the run before the
model loads. The
target is a softmax of the move values over `--temperature` points
(`--target values`) or all on the best move (`--target best`); the values are
`cautious` (value − 2 × std error, as the Teacher that passed its check plays)
or `raw`. The training positions are shuffled with `--seed` (a game's positions
sit together in the files), and again each further epoch; `--limit` keeps the
first N after the shuffle. AdamW, cosine schedule with `--warmup` as a share of
the steps. Loss per position: `-(target * log_probs).sum()`, averaged over the
step's positions.

### The first runs (plan step 3, Task 5)

```sh
# Learns 100 positions: the top letters must match almost always.
uv run train.py --train train-20k.prompted.jsonl --choose choose.prompted.jsonl \
  --limit 100 --epochs 20 --out runs/learn-100
# The comparison on 20,000 positions: learning rate × temperature (9 runs) ...
# Runs that wrote run.json are skipped, an interrupted one is resumed: after a
# crash, start the same loop again.
for lr in 1e-4 3e-4 1e-3; do for t in 1 2 4; do
  out=runs/lr$lr-t$t
  [ -f $out/run.json ] && continue
  resume=; [ -d $out/checkpoint ] && resume=--resume
  uv run train.py --train train-20k.prompted.jsonl --choose choose.prompted.jsonl \
    --lr $lr --temperature $t --out $out $resume
done; done
# ... the winner against all weight on the best move ...
uv run train.py --train train-20k.prompted.jsonl --choose choose.prompted.jsonl \
  --lr <lr> --temperature <t> --target best --out runs/best
# ... and the winner with the rules in the prompt.
uv run train.py --train train-20k.prompted.jsonl --choose choose.prompted.jsonl \
  --lr <lr> --temperature <t> --rules yes --out runs/rules
```

Each run is judged by value lost on the choosing positions. If leaving the
rules out costs more than 2% more value lost, the owner decides between
strength, speed and another base model.

### Checkpoints and `--resume`

Every `--save-every` optimizer steps (200, about 15 minutes at 7.4 positions
per second) the run writes `<--out>/checkpoint/`:

- `adapter/`: the LoRA adapter so far (`save_pretrained`);
- `trainer.pt`: the optimizer's and the scheduler's `state_dict` and torch's
  random states (CPU, and CUDA when there is a GPU);
- `state.json`: the arguments (as in `run.json`), the SHA-256 of every file,
  the epoch, the steps done, the order of the epoch's positions (indices into
  the shuffled list), the state of the shuffle's `random.Random`, the step
  losses so far and the training seconds so far.

It is written to `checkpoint.tmp/` first and put in place of the previous one
only when complete, so a crash while saving keeps the previous checkpoint.

After a crash, run the same command plus `--resume`. It goes on with the step
after the checkpoint; `run.json` covers the whole run (all step losses,
positions per second over the training time of all parts). The arguments
(except `--resume` and `--save-every`) and all files must be those of the
checkpoint, or the run stops (exit 2) before the model loads, naming what
differs. Without `--resume`, an `--out` that holds `checkpoint/` stops the run
(exit 2): pass `--resume` or pick another `--out`. Steps after the last
checkpoint are trained again. The adapter is saved to `--out` right after
training, before the choosing positions are judged; judging is not resumed.
`checkpoint/` is removed once `run.json` is written.

### What `--out` holds

The LoRA adapter (`save_pretrained`: `adapter_config.json`,
`adapter_model.safetensors`; load it with `probs.py --adapter`), and
`run.json`:

- `arguments`: every argument, defaults included;
- `sha256`: `train`, a list with one entry per `--train` file in order, and
  `choose`;
- `commit`: `git rev-parse HEAD`, `null` outside a checkout;
- `train_positions` (the total over all `--train` files), `choose_positions`, `steps`, `positions_per_second`
  (training only);
- `training_loss`: `{"step", "loss"}` for each tenth of the steps, the mean
  loss over that tenth;
- `choose`: on the choosing positions, `mean_loss` against the target,
  `value_lost` of the model's top letter (mean), `value_lost_by_kind`
  (`{"draw": {"mean", "positions"}, …}`) and `line`, the printed text
  (`model: value lost … over … positions | draw … | …`);
- `train_top_letter_match`: only with `--limit` and more than one epoch, the
  share of training positions whose top letter is the target's.

The same numbers are printed at the end of the run.

## Export

The app and `match.dart` load a GGUF file. `export.py` writes the model that
llama.cpp converts:

```sh
uv run export.py --base Qwen/Qwen3.5-0.8B --adapter <adapter dir> --out merged
```

`--base` (Hugging Face id or directory) is loaded in float32, the adapter in
`--adapter` is merged into it (merging in bf16 would add rounding error), and
the model and tokenizer are saved in bf16 to `--out`. Without `--adapter` the
base model is saved as it is.

### llama.cpp

Use llama.cpp at tag **`v1.1.1`** (commit
`1579b02545274244eb159d204218d8dfab37baf0`), so the converter and the runtime
agree. It is the one llamadart's native runtime is built from:
`llm_llamadart/pubspec.lock` has llamadart 0.27.1, which downloads
`leehack/llamadart-native` `v1.1.1-2` (`llamaCppTag` in its
`lib/src/hook/native_release_pins.dart`) and accepts only a runtime built from
that commit (`admittedLlamaCppRelease` and `admittedLlamaCppCommit` in its
`lib/src/backends/llama_cpp/runtime_admission.dart`). When llamadart is
upgraded, look these up again.

Once, outside this repository (the converter gets its own environment, with
llama.cpp's requirements, not `train/.venv`; building needs CMake and a C++
compiler). The converter needs the `transformers` that knows Qwen3.5
(`qwen3_5_text`, `Qwen3_5Tokenizer`), the one `train/` uses; llama.cpp's
requirements bring an older one, and the conversion then stops at the tokenizer:

```sh
git clone --depth 1 --branch v1.1.1 https://github.com/ggml-org/llama.cpp
cd llama.cpp
uv venv --seed --python 3.12
.venv/bin/pip install -r requirements/requirements-convert_hf_to_gguf.txt
.venv/bin/pip install transformers==5.27.1
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --target llama-quantize -j
```

### Converting and quantizing

From `train/`, with `LLAMA` set to the llama.cpp directory:

```sh
$LLAMA/.venv/bin/python $LLAMA/convert_hf_to_gguf.py merged --outtype f16 \
  --outfile merged-F16.gguf
$LLAMA/build/bin/llama-quantize merged-F16.gguf merged-Q4_K_M.gguf Q4_K_M
$LLAMA/build/bin/llama-quantize merged-F16.gguf merged-Q8_0.gguf Q8_0
```

### Choosing the quantization

The app's other models are Q4_K_M. Measure the value lost of the F16 and the
Q4_K_M file on the choosing positions, with the prompt the model was trained
with (`--rules no` unless it was trained with `--rules yes`):

```sh
cd ../llm_llamadart
dart run bin/value_lost.dart --model ../train/merged-F16.gguf \
  --positions ../train/choose.prompted.jsonl --rules no
dart run bin/value_lost.dart --model ../train/merged-Q4_K_M.gguf \
  --positions ../train/choose.prompted.jsonl --rules no
```

If Q4_K_M loses more than 5% more value than F16 (its value lost is above 1.05
times F16's), use Q8_0; otherwise Q4_K_M.

## Rebuilding the starting network (E2)

E2 is a 640 → 512 → 512 → 160 network trained on 500,000 labelled positions
(`docs/training/2026-12-small-net-spike.md`). It played in an
earlier version of the app. `net512-r1`, which Levels 1 and 2 use now, has the same
layout: it started from E2, got better by playing against itself and then learned
from the search in 18,000 games. The scripts for playing against itself are not on
`master` yet, so the steps below rebuild E2, the starting point, not the app's
network. The search step is the next section.

Start from the label files, or get them back from the published dataset
([gin-rummy-teacher-positions](https://huggingface.co/datasets/dennis-brutski/gin-rummy-teacher-positions)):
`python from_parquet.py <dataset folder> .` in `train/` writes `train-200k-meld.jsonl`
(the `teacher-160` part), `train-500k-part0…5.jsonl` (the `teacher-640` part, 50,000
rows each in order) and `choose-meld.jsonl` (the test split). Then in `engine/` (bash):

```bash
for p in 0 1 2 3 4 5; do dart run bin/net_data.dart ../train/train-500k-part$p.jsonl ../train/net-train-part$p.jsonl; done
cat ../train/net-train-part{0,1,2,3}.jsonl > ../train/net-train-new-200k.jsonl
dart run bin/net_data.dart ../train/train-200k-meld.jsonl ../train/net-train-200k-meld.jsonl
dart run bin/net_data.dart ../train/choose-meld.jsonl ../train/net-choose-meld.jsonl
```

Then in `train/` (the network scripts need torch and numpy, see `.venv`):

```sh
# The 160-deal errors are about twice the 640-deal ones: halve them before mixing.
python net/halve_errors.py net-train-200k-meld.jsonl net-train-200k-meld-halved.jsonl
# This order: the new 200k, the halved 200k, parts 4 and 5 (500,000 lines).
cat net-train-new-200k.jsonl net-train-200k-meld-halved.jsonl net-train-part4.jsonl net-train-part5.jsonl > net-train-mix-e2.jsonl
python net/train_net.py --train net-train-mix-e2.jsonl --choose net-choose-meld.jsonl \
  --out net-e2.json --epochs 80 --swap-suits
python net/export_bin.py net-e2.json net-e2.bin   # E2 in the app's GNN1 format
```

Training keeps the epoch with the lowest value lost on
`net-choose-meld.jsonl`. The order and the halving were checked line by line against the mix E2
was trained on (2026-12-21); training itself is not bit-for-bit repeatable.

## Learning from the search on the RTX 3080 machine

`learn_round.py` does a whole round: the bot plays games against itself and
records how good each move was (`engine/bin/search_games.dart`), then a network
learns from that (`net/learn_from_search.py`). Both steps use the graphics card.

**Nobody has run this on the card yet.** Do the two checks below first.

### Install and build

After the steps of `docs/training/windows-rtx-3080.md` (with `build-essential`
and `uv sync`), also install [Rust](https://rustup.rs) and
[Dart](https://dart.dev/get-dart) 3.14 or newer. CUDA's own compiler (`nvcc`)
is not needed. Then:

```sh
(cd engine && dart pub get)
cd train
uv run net/build_native.py
```

This writes `libfastnet.so` (the playouts, for this PC's processor) and
`libcardnet.so` (the network, through the PyTorch in `train/.venv`) to
`train/runs/native/`. Build again after a `git pull` or a new PyTorch.

### Files to copy

The networks and tables are not in git. Copy these from `train/runs/` on the
main PC to `train/runs/` here:

- the network that plays, and the one that learns if it is another (`.json` or
  `.gnn`; the two may have different widths);
- the guessing network, which deals the opponent's cards one by one (1153 inputs,
  52 outputs);
- the win table that `WIN_TABLE` named there (`.json`).

### Check

In `train/`, with the names of your files:

```sh
(cd ../engine && dart compile exe bin/playout_check.dart -o ../train/runs/native/playout_check)
export FASTNET=$PWD/runs/native/libfastnet.so CARDNET=$PWD/runs/native/libcardnet.so
export NET_DEVICE=cuda WIN_TABLE=runs/table.json
# Same play: at least 99.5% of the playouts make the same moves as on the processor, or it fails.
runs/native/playout_check same runs/plays.json
# Speed: the same games on the processor and on the card, about a minute each.
runs/native/playout_check speed runs/plays.json runs/guesser.json
```

`speed` prints for both ways the games per hour and the share of the time spent
guessing hands (on the processor in both), and for the card the average batch
and how much of the time the network was busy. Two numbers after the networks
change the seconds (60) and the games played at the same time on the card (4
per processor thread): `speed runs/plays.json runs/guesser.json 60 96`. If the
network is busy most of the time, the card is the limit; if not, the processor
is, or too few games run at the same time.

### Start, and go on after a stop

```sh
uv run learn_round.py --plays runs/plays.json --learns runs/learns.json \
  --guesser runs/guesser.json --win-table runs/table.json \
  --first-seed 5000000 --games 18000 --out runs/round-1 --device cuda
```

- Ctrl+C is safe. The same command goes on: finished parts of 1,000 games stay,
  a half one is played again. The training starts again from its beginning.
- A folder belongs to one round: with other networks, another win table, other
  seeds or another number of games it refuses to go on.
- Take seeds no earlier round used. All must be below 2^24 (16,777,216).
- The last 1,000 games only measure the result (`gain` in the training's lines).
- `--jobs` sets how many games run at the same time; take the best from `speed`.
- The result is `learned.json` and `learned.gnn` in `--out`. The training keeps
  all recordings in main memory (`du -sh runs/round-1`); WSL gets half of the
  PC's memory unless `.wslconfig` says otherwise.
- With `--device cuda` and no usable card it stops; it never goes on with the
  processor. Without `--device`, the processor does both steps, the playouts one
  after the other.

## Tests

From the repo root, with Python 3.12 and nothing else installed:

```sh
python3 -B -m unittest discover -s train/tests -p '*_test.py' -t train
```

`bash tool/check.sh` runs them too, with a syntax check of every `train/**/*.py`.
