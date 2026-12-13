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
- `tests/`: `unittest` tests of the plain-Python code.

The torch scripts come later; the repo's checks only check their syntax.

## Tests

From the repo root, with Python 3.12 and nothing else installed:

```sh
python3 -B -m unittest discover -s train/tests -p '*_test.py' -t train
```

`bash tool/check.sh` runs them too, with a syntax check of every `train/**/*.py`.
