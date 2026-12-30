---
license: apache-2.0
base_model: Qwen/Qwen3.5-0.8B
tags:
  - gguf
  - gin-rummy
  - card-game
---

# Gin Rummy Qwen3.5 0.8B (GGUF)

Qwen3.5 0.8B fine-tuned to pick moves in two-player gin rummy. It is made for the app
[Gin Rummy vs Local AI](https://github.com/dennis-brutski/gin-rummy-vs-llm), where it runs on the
phone's CPU through llama.cpp.

**It is not the strongest player.** It beats the simple Greedy bot, but loses to the Teacher it
learned from. The small network [gin-rummy-mlp](https://huggingface.co/dennis-brutski/gin-rummy-mlp)
plays about as well (the same against Greedy, a little better against the Teacher, within the noise)
and answers in a millisecond. It is an experiment in how well a small language model
learns a card game, not the strongest player.

| Opponent | Model wins | Games |
|---|---|---|
| Greedy bot | 70.0% [65.3–74.3] | 400 |
| Teacher (160 deals) | 41.3% [35.9–47.0] | 300 |
| Greedy bot, *untrained* Qwen3.5 0.8B | 0% | 100 |

## Files

| File | Quantization | Size |
|---|---|---|
| `gin-rummy-qwen3.5-0.8b-Q4_K_M.gguf` | Q4_K_M (the app's) | 535 MB |
| `gin-rummy-qwen3.5-0.8b-Q8_0.gguf` | Q8_0 | 812 MB |

`gin-rummy.json` tells the app how to use the model when you add it with this page's link.

## How it plays

It is not a chat model, and it doesn't reason: it can't say why it picks a move. A model that gives
reasons is a possible plan for the future. It is used in **score mode** with the repo's short prompt (prompt version
`v2-short`, no rules text): the prompt describes the position and lists the legal moves as letters
`A`, `B`, …; no text is generated, and the move whose letter gets the highest next-token probability
is played. The prompt is built by `llm/` in the repo; to play it on a PC:

```sh
cd llm_llamadart
dart run bin/match.dart --model hf://dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf/gin-rummy-qwen3.5-0.8b-Q4_K_M.gguf \
  --vs greedy --mode score --rules no --games 20 --seed 1
```

## Training

LoRA fine-tuning (`train/train.py`) on the 200,000 positions of the
[`teacher-160`](https://huggingface.co/datasets/dennis-brutski/gin-rummy-teacher-positions) part of
the dataset: the target is a distribution over the legal moves from the Teacher's value of each
move, so the model learns from every move's value, not only the best one. The Teacher is a bot that
plays each move out over 160 imagined deals. Merged, converted and quantized with llama.cpp. Details:
[`train/README.md`](https://github.com/dennis-brutski/gin-rummy-vs-llm/blob/master/train/README.md)
and [`docs/training/`](https://github.com/dennis-brutski/gin-rummy-vs-llm/tree/master/docs/training).

## Licence

Apache-2.0, like the base model [Qwen/Qwen3.5-0.8B](https://huggingface.co/Qwen/Qwen3.5-0.8B); the text
is in `LICENSE`. Changed by Dennis Brutski in 2026: fine-tuned on gin rummy positions as described
above, merged, converted to GGUF and quantized. The code in the repo is MIT.
