---
license: mit
tags:
  - gin-rummy
  - card-game
  - imperfect-information
---

# Gin Rummy nets

The four small networks inside the app
[Gin Rummy vs Local AI](https://github.com/dennis-brutski/gin-rummy-vs-llm), the same files as in its
`app/assets/net/`. Two pick moves in two-player gin rummy, two guess the opponent's hidden cards.

| File | What it does | Layers | Weights |
|---|---|---|---|
| `net512-r1.bin` | picks a move; the app's Level 1 and Level 2 bots | 640 → 512 → 512 → 160 | 672,928 |
| `net1024-r4.bin` | picks a move; the app's Level 3 bot, the strongest | 640 → 1,024 → 1,024 → 160 | 1,869,984 |
| `hand-deal.bin` | deals likely opponent hands card by card, for the search of Levels 2 and 3 | 1,153 → 512 → 512 → 52 | 880,180 |
| `hand-guess.bin` | the chance that the opponent holds each card, shown on the table by a setting | 1,100 → 512 → 512 → 52 | 853,044 |

The names of the first two say the width of the layers and the round of training.

## How strong they are

Without search, one look at the cards per move, 20,000 games each (10,000 for `net512-r1` against Careful):

| Network | Opponent | Wins |
|---|---|---|
| `net512-r1` | Careful, the repo's rule-based bot | 64.9% ± 0.9 |
| `net1024-r4` | Careful | 67.0% ± 0.7 |
| `net1024-r4` | `net512-r1` | 55.1% ± 0.7 |

The app's Level 2 and 3 bots add a search: they play their best moves out against hands dealt by
`hand-deal.bin`, and are stronger than the networks alone.

## Format

`GNN1`, little-endian: the four letters `GNN1`, uint32 layer count, then per layer uint32 outputs,
uint32 inputs, the weights row by row and the biases as float32. There is a ReLU between the layers.
The engine's `NetWeights` reads them. The inputs and outputs are described in the repo:
`engine/lib/src/bots/net_layout.dart` for the first two, `engine/lib/src/guess_layout.dart` for the others.
Only legal moves are considered.

## Training

- **`net512-r1`** started from [gin-rummy-mlp](https://huggingface.co/dennis-brutski/gin-rummy-mlp),
  got better by playing against itself, and then learned from the values the search found in 18,000
  games.
- **`net1024-r4`** is a wider copy of it after three more rounds of 18,000 games.
- **`hand-guess`** learned from 75,000 games of bots with mixed styles, **`hand-deal`** from 75,000 games of
  `net512-r1` and 20,000 against five other gin bots.

What worked and what did not:
[`docs/training/2026-12-learning-from-search.md`](https://github.com/dennis-brutski/gin-rummy-vs-llm/blob/master/docs/training/2026-12-learning-from-search.md).

## Licence

MIT, Copyright (c) 2026 Dennis Brutski.
