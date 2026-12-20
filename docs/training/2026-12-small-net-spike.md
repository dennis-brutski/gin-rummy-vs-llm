# Spike: a small network instead of an LLM

2026-12-20, branch `spike/small-net`. Throwaway code: no tests beyond `dart analyze`.

The goal is now a very strong player, LLM or not. Qwen3.5-0.8B takes 30–120 ms per decision on
the GPU, too slow for self-play or for playing hands out inside the Teacher. The question: can a
small network copy the Teacher as well as Qwen does?

## What it is

A three-layer MLP (about 670,000 weights): 640 inputs → 512 → 512 → 160 scores, one per possible
move; it plays the legal move with the highest score.

- **Inputs** (`engine/lib/src/bots/net_player.dart`): hand, discard pile, its top, cards the
  opponent must hold, cards it threw and refused, the card taken this turn (blocks of 52); phase,
  scores, stock, cards thrown; deadwood after each possible discard, unseen cards that would make a
  meld; and Careful's move.
- **Data:** the same as c200k-meld: `train-200k-meld` (200k positions, Teacher with 160 deals,
  cautious values, temperature 2). `engine/bin/net_data.dart` turns them into inputs (11 s).
- **Training** (`train/net/train_net.py`): about 40 s on the CPU (24 threads).
- **Playing:** `net:<weights.json>` in `evaluate.dart` and `value_lost.dart`;
  `engine/bin/net_vs.dart` prints each game as it ends.

## Results

Value lost on `choose-meld` (2,000 positions, 640 deals); games from seed 9,400,000.

| Network | Value lost | vs Greedy (2,000) | vs Careful (2,000) |
|---|---|---|---|
| Cards only | 1.04 | 37.8% | |
| + deadwood per discard, cards that make a meld | 0.86 | 64.5% | |
| + Careful's move (`net-200k-d`) | **0.85** | **67.7%** [65.6–69.7] | 47.7% [45.5–49.9] |
| c200k-meld (Qwen), for comparison | 0.88 | 70.0% [65.3–74.3] (400) | |

- A bigger network (1,024 units, 3 layers), refused cards, and counting knock positions more made
  no difference.
- `net-200k-d` against Patient: 60.5% (2,000 games).
- **Against the 640-deal Teacher, 20 games:** 10–10, points 213 to 207. Far too few games for a
  verdict; Qwen won 41.3% of 300 against the 160-deal Teacher.
- **Speed:** a decision takes about 1 ms on the CPU (Careful 8 µs); 2,000 games against a bot take
  30–60 s.

## Where it goes wrong

On its 200k training positions, the Teacher keeps Careful's move in 83%, the network in 87%. Where
the Teacher leaves Careful (17% of positions), the network follows it only 66% of the time. The
Teacher's own pick loses 0.68 points against its raw values, the network 0.94.

Weighting those positions more (`--deviate-weight`) made it worse in games:

| Weight | Value lost | Knock or gin | vs Careful | vs Greedy |
|---|---|---|---|---|
| 1 (`net-200k-d`) | 0.85 | 0.97 | 47.7% | 67.7% |
| 3 | 0.86 | 1.15 | 45.8% | 64.5% |
| 5 | **0.83** | 1.35 | 44.8% | 65.1% |

Weight 5 has the best value lost and loses most in games, mostly through knocks: value lost misled
once more. Plain training stays.

## Next

- Train on 500k positions (200k-meld + 300k new at 640 deals) and test against the Teacher.
- For expert iteration the network must get about ten times faster in playouts: a smaller network
  for playouts, float32 arithmetic, inputs straight from the playout's bits.
- Into the app (as a factory issue with tests) once it beats the Teacher.
