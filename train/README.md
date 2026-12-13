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
- `probs.py` (torch): the model's letter probabilities for the first positions
  of a file. `compare_probs.py` (standard library): compares two such files.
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
# 1. The base model as an unquantized (F16) GGUF: export.py --base Qwen/Qwen3.5-0.8B
#    --out base (it comes with the export task), then llama.cpp's
#    convert_hf_to_gguf.py base --outtype f16 --outfile base-F16.gguf.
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

## Tests

From the repo root, with Python 3.12 and nothing else installed:

```sh
python3 -B -m unittest discover -s train/tests -p '*_test.py' -t train
```

`bash tool/check.sh` runs them too, with a syntax check of every `train/**/*.py`.
