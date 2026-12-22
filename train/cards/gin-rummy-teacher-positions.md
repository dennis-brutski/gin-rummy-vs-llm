---
license: mit
tags:
  - gin-rummy
  - card-game
  - imperfect-information
configs:
  - config_name: teacher-160
    data_files:
      - split: train
        path: teacher-160/train.parquet
      - split: test
        path: test.parquet
  - config_name: teacher-640
    data_files:
      - split: train
        path: teacher-640/train.parquet
      - split: test
        path: test.parquet
---

# Gin Rummy Teacher positions

500,000 positions from two-player gin rummy games, each with **the value of every legal move**
according to the Teacher, a bot that plays each move out over many imagined deals. The fine-tuned
[Qwen](https://huggingface.co/dennis-brutski/gin-rummy-qwen3.5-0.8b-gguf) and the
[MLP](https://huggingface.co/dennis-brutski/gin-rummy-mlp) of the app
[Gin Rummy vs Local AI](https://github.com/dennis-brutski/gin-rummy-vs-llm) learned from them. Use them
to train your own player and see whether it beats those, or the Teacher.

The 300,000 newer positions also carry each move's value **with the opponent's real hand known**:
what a player who could see the cards would get.

| Part | Positions | Teacher deals per move | Game seeds | Extra |
|---|---|---|---|---|
| `teacher-160` | 200,000 | 160 | 1–37,757 | |
| `teacher-640` | 300,000 | 640 | 1,000,000–1,110,349 | `real_hand_*` columns |
| test split (both) | 2,000 | 640 | 9,000,000–9,001,999 | held out: the repo's "value lost" measure |

## A row

The full position, both hands and the stock included, as the repo's engine writes it; cards as text
(`"10♥"`, `"A♠"`).

| Column | Meaning |
|---|---|
| `seed`, `hand_no`, `dealer`, `turn`, `phase` | which game, which hand, who deals, whose turn, and the turn's phase (`upcard`, `draw`, `discard`) |
| `hands`, `stock`, `discard_pile` | both hands (seat 0, seat 1), the stock in order, the discard pile (top last) |
| `scores`, `hands_won` | the game score before this hand (game to 100) and the hands won so far, for seats 0 and 1 |
| `history` | the hand's moves so far: `seat` and `action` |
| `taken_this_turn` | the card taken from the pile this turn, if any |
| `legal` | the legal moves, as text (`draw stock`, `discard 7♣`, `knock, discarding 2♦`, …) |
| `values`, `std_errors` | for each move in `legal`, in that order: the Teacher's value and its standard error |
| `teacher`, `greedy` | the move the Teacher plays, and the Greedy bot's move |
| `real_hand_values`, `real_hand_std_errors`, `real_hand_best` | `teacher-640` only: the same with the opponent's real hand known (160 deals), and that player's move |

**A value** is the average points of the hand for the player to move, from their seat (negative when
they lose it), over the Teacher's imagined deals of the unseen cards, each played out by the Careful
bot's rules. The Teacher plays the Careful bot's move unless another is better by more than 2
standard errors. The player to move sees only their own hand, the pile and the history: a model must
not read the other hand or the stock.

## What the real-hand values show

The Teacher loses 2.64 points per decision against the player who sees the cards; knock timing is
about 39% of that, though such positions are only 1 in 15. Training a network on these values
directly made it weaker. Details:
[`docs/training/2026-12-real-hand-values.md`](https://github.com/dennis-brutski/gin-rummy-vs-llm/blob/master/docs/training/2026-12-real-hand-values.md).

## Rebuilding prompts and network inputs

The repo's tools turn rows back into what the models were trained on: the `llm` package's prompts
command for the language model's prompts, and `engine/bin/net_data.dart` for the network's inputs
(see `train/README.md`). `train/from_parquet.py` writes the rows back as the engine's own
position-line files: `teacher-160` is `train-200k-meld.jsonl`, `teacher-640` is
`train-500k-part0…5.jsonl` (50,000 rows each, in order), the test split is `choose-meld.jsonl`.

## Licence

MIT, Copyright (c) 2026 Dennis Brutski.
