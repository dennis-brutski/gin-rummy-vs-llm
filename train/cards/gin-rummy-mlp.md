---
license: mit
tags:
  - gin-rummy
  - card-game
---

# Gin Rummy MLP

A small network (640 inputs → 512 → 512 → 160 moves, about 670,000 weights) that picks moves in
two-player gin rummy. This is E2, which was the Neural bot of the app
[Gin Rummy vs Local AI](https://github.com/dennis-brutski/gin-rummy-vs-llm) before the self-play
network: the app now plays with the stronger
[gin-rummy-nets](https://huggingface.co/dennis-brutski/gin-rummy-nets), which started from E2. E2 answers in about a millisecond.

| Opponent | Wins | Games |
|---|---|---|
| Careful bot | 57.7% [56.7–58.7] | 10,000 |
| Greedy bot | 70.1% [69.2–71.0] | 10,000 |
| Teacher (160 deals) | its predecessor E: 45.7% [40.1–51.3] (E2 has no match of its own) | 300 |

It plays about as well as the fine-tuned language model
[gin-rummy-qwen3.5-0.8b-gguf](https://huggingface.co/dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf)
(70.1% against 70.0% versus Greedy; against the Teacher 45.7% against 41.3%, within the noise), and it answers
in about a millisecond where the language model needs seconds. Against the Teacher it learned from it is probably still behind; 300 games don't
prove it.

## Files

| File | Format |
|---|---|
| `gin-rummy-mlp.bin` | the app's `GNN1` binary: uint32 layer count, then per layer uint32 outputs, uint32 inputs, the weights row by row and the biases as float32, little-endian |
| `gin-rummy-mlp.json` | the training script's JSON (`layers`: `w`, `b`) |

## Inputs and outputs

The 640 inputs describe the position from the player's view (own hand, the discard pile, what the
opponent took, threw and passed, the stage of the hand, and the Careful bot's move); the 160 outputs
are the moves (draw, take, pass, discard, knock and gin with each card). Only legal moves are
considered. The encoding is `netFeatures` and `netActionIndex` in the repo's engine
(`engine/lib/src/bots/net_player.dart`), and the engine's `NetPlayer` / `NetWeights` load and play these files.

## Training

Trained on 500,000 positions of the
[dataset](https://huggingface.co/datasets/dennis-brutski/gin-rummy-teacher-positions): the target is
a softmax over each move's Teacher value minus twice its standard error, suits swapped at random,
80 epochs. The exact steps are in
[`train/README.md`, "Rebuilding the Neural bot's network (E2)"](https://github.com/dennis-brutski/gin-rummy-vs-llm/blob/master/train/README.md).
Results: [`docs/training/2026-12-small-net-spike.md`](https://github.com/dennis-brutski/gin-rummy-vs-llm/blob/master/docs/training/2026-12-small-net-spike.md).

## Licence

MIT, Copyright (c) 2026 Dennis Brutski.
