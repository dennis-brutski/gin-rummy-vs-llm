# Design: SmolLM2 in score mode, next to Qwen3.5

**Status: DRAFT, not built.** Not approved. Written 2026-12-16 from a brainstorm with the owner.
Runs after the 200,000-position Qwen run has freed the RTX 3080.

## Why

In score mode the model is a classifier: it reads one position (about 520 characters, about
200 tokens) and spreads its probability over the move letters. Size barely mattered for gin
rummy networks (Kelidari et al. 2026), and small from-scratch transformers played strong chess
by copying an engine (Ruoss et al. 2024). So a much smaller language model may play as well as
Qwen3.5 0.8B. If it does, the phone gets:
- **Faster moves:** about 1 s per move now.
- **A smaller download:** about 510 MB now.
- **Room for the planned text moves:** the draft design
  `2026-12-16-text-moves-and-reasons-design.md` scores about 11 move texts per decision, which
  is its biggest speed risk.

The owner chose SmolLM2 (Hugging Face) and asked: which size, and does the smallest work in
score mode without reasons?

## Goals

- Train SmolLM2-135M-Instruct and SmolLM2-360M-Instruct in score mode on the same 100,000
  positions and settings as c100k. Measure them the same way.
- **Keep the Qwen pipeline working exactly as today.** The owner must be able to train Qwen or
  SmolLM2 with the same scripts.

## Non-goals

- Reasons or text moves; those are the other draft design.
- Full fine-tuning (see Approaches).
- SmolLM2-1.7B: larger than Qwen3.5 0.8B, so no gain for the phone.
- Changes to the app: a SmolLM2 GGUF in the phone's local models folder already plays in score
  mode without rules (`FolderLocalModels`).

## Anti-goals

- Any change to a Qwen command line, default or result. The Qwen defaults stay
  (`--base Qwen/Qwen3.5-0.8B`, lr 3e-4, rank 32, alpha 32).
- Training a SmolLM2 model before the probability check has passed for it.

## What exists already (checked 2026-12-16)

The pipeline does not hard-code Qwen:
- **`train.py`, `export.py`, `probs.py`** take `--base` (any Hugging Face id or directory).
  The model is loaded with `AutoModelForCausalLM`, and LoRA uses `target_modules='all-linear'`.
  The run's arguments, `--base` included, are stored in the checkpoint and `run.json`.
- **The prompt** is built by the model's own chat template on both sides:
  - Python: `prompt_ids` in `gin_train/model.py`, via `apply_chat_template`.
  - llamadart 0.27.1: renders the GGUF's own Jinja template through its ChatML handler
    (`generic_handler.dart`).
- **`llm_llamadart`** (`match.dart`, `value_lost.dart`, `probs.dart`) and the app's local
  models folder take any GGUF.

What is SmolLM2-specific (read from Hugging Face, 2026-12-16):
- **Architecture:** `LlamaForCausalLM`, tied input and output embeddings, vocabulary 49,152,
  context 8,192 tokens.
  - 135M: hidden size 576, 30 layers.
  - 360M: hidden size 960, 32 layers.
- **Chat template:** ChatML, the same for both sizes. **If the first message is not a system
  message, it adds:**
  `<|im_start|>system\nYou are a helpful AI assistant named SmolLM, trained by Hugging Face<|im_end|>`.
  - Our prompts without rules have no system message, so both sides add this line.
  - This costs about 20 extra tokens per prompt.
- **BOS:** the BOS token is `<|im_start|>`. llamadart adds the BOS only when the prompt does
  not already start with it, and every ChatML prompt starts with it. So no doubled BOS is
  expected.
- **Padding:** the pad token is `<|im_end|>`. `gin_train` pads with id 0 and masks the
  padding, so this does not matter.

## Approaches considered

- **A. LoRA with the existing scripts, no code change (chosen).**
  - SmolLM2 runs through `--base` with the same settings as c100k.
  - Only the docs change: a README section on other base models, and the results.
  - The Qwen pipeline cannot break, because no code changes.
- **B. Full fine-tuning for the small models.** Both sizes fit on the 3080 (about 2 GB and
  5.5 GB of training state, NotebookLM, unchecked). SmolLM2's own post-training was full
  fine-tuning. Not chosen for now:
  - It needs new code paths in `train.py`, checkpoints and `export.py`, which risks the Qwen
    pipeline.
  - LoRA on all linear layers recovers about 97% of full fine-tuning's gain at 0.6B (Schulman
    et al. "LoRA Without Regret" via NotebookLM, unchecked).
  - Revisit only if LoRA SmolLM2 comes close but not close enough.
- **C. A new tiny network instead of an LLM.** Dropped: it cannot give reasons, which the owner
  wants later.

## The runs

### 1. Probability check first, for each size

Use the existing procedure (`train/README.md`, "Same numbers on both sides"), with
`--base HuggingFaceTB/SmolLM2-360M-Instruct`, then the same for 135M:
1. `export.py`, then `convert_hf_to_gguf.py` to F16.
2. `probs.py` (Python) and `probs.dart` (llamadart) on 100 choosing positions, `--rules no`.
3. `compare_probs.py`: every probability must agree within 0.01.

If the check fails, no training. The likely causes: llamadart's handler detection picks a
different template for SmolLM2, or a tokenizer difference. The fix belongs in our code or
the GGUF metadata, and needs its own small design.

Also check the letter tokens: `letter_ids` asserts that the first tokens of `A`, `B`, … all
differ. That holds unless SmolLM2's tokenizer merges letters unexpectedly; the first training
run would stop on it.

### 2. Training

Same data and settings as c100k (`runs/c100k-lr3e-4-t2`): the first 100,000 positions of
`train-200k.prompted.jsonl`, the 2,000 choosing positions, cautious values, T = 2, lr 3e-4,
rank 32, alpha 32, batch 32, 1 epoch, seed 1. **Copy c100k's exact command from its
`run.json` on the 3080 and change only `--base` and `--out`.** That keeps the data selection
identical, whether it was `--limit` or a cut file.

| Run | `--base` | `--out` |
|---|---|---|
| s135-c100k | `HuggingFaceTB/SmolLM2-135M-Instruct` | `runs/s135-c100k-lr3e-4-t2` |
| s360-c100k | `HuggingFaceTB/SmolLM2-360M-Instruct` | `runs/s360-c100k-lr3e-4-t2` |

- **Learning rate:** lr 3e-4 keeps the comparison with c100k clean. NotebookLM reports that
  the best LoRA learning rate is about 1e-3 for models from 0.6B up (unchecked). If a
  SmolLM2 run's loss falls clearly more slowly than c100k's, a second run at lr 1e-3 for that
  size is the next step.
- **Time:** expected well under the Qwen run's about 2 h per 100k positions; to be measured.

### 3. Measuring

- **Value lost** on the 2,000 choosing positions, from `run.json`, with the split by draw,
  discard and knock or gin, against c100k's 1.03 (draw 0.42, discard 1.74, knock or gin 0.89).
- **For the better size:** export to GGUF, quantize to Q4_K_M, and run 400 games against
  Greedy on the GPU (`match.dart --device gpu`, seeds 9,400,000+). Compare with c100k's
  64.5% [59.7–69.0].
- **Phone:** speed per move with the Q4_K_M file in the local models folder, next to c100k.
- **Results** go into `docs/training/` like the earlier runs. Record the file size and the
  SHA-256 of each GGUF.

### Decision rule (proposal)

- A SmolLM2 model that wins **at least about 60%** of the 400 games, within c100k's interval,
  and is clearly faster on the phone, becomes the main model for score mode.
- Otherwise Qwen stays the main model, and SmolLM2 stays documented as a tried option.

## Constraints

- The 3080 (10 GB) trains one run at a time; SmolLM2 waits for the 200k Qwen run.
- Seed ranges are unchanged: below 9,000,000 train, 9,000,000 to 9,499,999 choose (the games
  use 9,400,000+), 9,500,000+ final.
- The GGUF converter needs a `transformers` version that knows both Qwen3.5 and Llama. The one
  `train/` pins knows both.

## Left to the builder (the owner runs the 3080; Claude writes docs)

- README wording for "other base models".
- Whether to run 135M and 360M one after the other, or only 360M first if time is short.

## Open points

- Whether llamadart's template detection treats SmolLM2 as generic ChatML. This is not traced
  through its registry; the probability check settles it.
- Whether lr 1e-3 is better for the small models.
- Phone speed has not been measured for either size.

## Sources

- Hugging Face model cards and configs for SmolLM2-135M-Instruct and SmolLM2-360M-Instruct
  (read 2026-12-16).
- NotebookLM, "How to train small LLMs" notebook (2026-12-16), not checked against the
  papers:
  - SmolLM2 paper (arXiv 2502.02737): 135M and 360M post-trained with full fine-tuning.
  - "LoRA Without Regret": all-linear LoRA comparable to full fine-tuning.
  - A Qwen3 scaling study: LoRA learning rate about 1e-3 from 0.6B to 32B.
- Kelidari et al. 2026 (arXiv 2607.06854); Ruoss et al. 2024 (arXiv 2402.04494).
