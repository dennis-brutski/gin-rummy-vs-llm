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

## More data, better labels, swapped suits

All on 2026-12-20, with the same 2,000 test positions and game seeds as above, 2,000 games against
each bot. "Old" positions are `train-200k-meld` (160 deals) and `train-200k-b`; "new" ones are
200,000 from seeds 1,000,000–1,070,260, labelled with 640 deals (parts 0–3, about 2 h 10 min per
50,000 on the main PC).

| Network | Training data | Value lost | vs Careful | vs Greedy |
|---|---|---|---|---|
| `net-meld-25000` | 25k old | 0.97 | 38.6% [36.5–40.8] | 58.1% [55.9–60.2] |
| `net-meld-50000` | 50k old | 0.97 | 42.9% [40.7–45.0] | 64.8% [62.6–66.8] |
| `net-meld-100000` | 100k old | 0.90 | 44.8% [42.6–47.0] | 64.6% [62.5–66.7] |
| `net-200k-d` | 200k old | 0.85 | 47.7% [45.5–49.9] | 67.7% [65.6–69.7] |
| `net-meld-plus-b` (the app's Neural bot) | 307k old | 0.89 | 49.8% [47.6–51.9] | 67.3% [65.2–69.3] |
| A | 200k new | 0.71 | 49.5% [47.3–51.7] | 67.2% [65.1–69.2] |
| B | 200k new + 200k-meld | 0.78 | 50.6% [48.4–52.8] | 66.8% [64.8–68.9] |
| C | as B, penalty matched | 0.68 | 51.3% [49.1–53.5] | 66.3% [64.2–68.3] |
| D | 200k new, suits swapped | 0.69 | 55.5% [53.4–57.7] | 69.9% [67.9–71.9] |
| D4 | as D, 80 epochs | 0.63 | 55.0% [52.9–57.2] | **71.4%** [69.4–73.3] |
| **E** | as C, suits swapped, 80 epochs | **0.59** | **57.2%** [55.0–59.4] | 70.3% [68.3–72.3] |

A, B, C and D trained for 20 epochs. The weights kept are those of the epoch with the lowest value
lost on these same 2,000 positions, so that column flatters every network a little.

- **Swapping the suits is the clear gain:** 6 points more against Careful for the same data (A
  and D). The suits are interchangeable in gin, so each time a position is seen its suits are
  swapped at random (`train_net.py --swap-suits`, branch `experiment/net-data-mix`).
- **Labels with 640 deals** lower value lost a lot (0.85 to 0.71) but show no clear gain in games.
- **Old and new labels don't quite mix.** The target is value − 2 × standard error, and the error
  with 160 deals is about twice as large, so the old labels are more cautious. Halving the old
  errors (C) undoes that: value lost falls from 0.78 to 0.68. In games A, B and C are too close to
  separate.
- **E and D4 are too close to separate in games.** E's best epoch was 56 of 80, so longer training
  won't help.

### E against the Teacher

300 games against today's Teacher (160 deals), seed 9,600,000: **E wins 45.7% [40.1–51.3]**, points
199 to 215. The Teacher is probably still ahead, but 300 games don't prove it. Qwen won 41.3%
[35.9–47.0] in its own test, so E looks better, within the noise.

The app's Neural bot is `net-meld-plus-b`, not E, and has not played the Teacher.

Logs: `train/runs/net-data-curve.log`, `net-abcd.log`, `net-e-vs-teacher.log`. Weights:
`train/net-abcd-*.json`. None are in git.

## All 300k new positions, and the guess as inputs

2026-12-20 and 21. Parts 4 and 5 (labelled on the RTX 3080 PC) bring the new positions to 300,000,
seeds 1,000,000–1,110,349. Each network trains 80 epochs with suits swapped and plays 10,000
games against each bot (seed 9,400,000), so a gap of about 1 point shows.

| Network | Training data | Guess inputs | Value lost | vs Careful | vs Greedy |
|---|---|---|---|---|---|
| E | 200k new + 200k old | no | 0.59 | 57.4% [56.4–58.4] | 69.8% [68.9–70.7] |
| **E2** | 300k new + 200k old | no | **0.55** | **57.7%** [56.7–58.7] | 70.1% [69.2–71.0] |
| N-new | 300k new | no | 0.60 | 56.9% [55.9–57.8] | 69.5% [68.5–70.3] |
| G-new | 300k new | yes | 0.59 | 56.6% [55.6–57.6] | 69.0% [68.1–69.9] |
| G-mix | 300k new + 200k old | yes | 0.58 | 57.9% [56.9–58.9] | 70.1% [69.2–71.0] |

"Old" positions have their standard errors halved, as in C. The guess inputs are the 52 card chances
of the guessing network (`2026-12-stronger-teacher.md`, Step 3), before Careful's move
(`net:<weights.json>+guess:<guess weights>`, `train_net.py --guess`, branch `experiment/guess-hand`).

- **100,000 more positions change nothing in games** (E against E2), though value lost falls again.
- **Keep the old positions:** with them the network is ahead both times (E2 against N-new +0.8,
  G-mix against G-new +1.3), as B and C were ahead of A.
- **The guess as inputs adds nothing** (G-new against N-new −0.3, G-mix against E2 +0.2), as giving a
  small network the opponent's real hand did not help in arXiv 2607.06854.
- **The network has plateaued:** it copies today's Teacher about as well as it can. A stronger
  network needs a stronger Teacher.

E2 replaces `net-meld-plus-b` as the app's Neural bot (PR #230). Its games against the Teacher were
not played, as it is no better than E.

Logs: `train/runs/net-e2.log`, `net-guess.log`, `net-*-10k.log` (not in git).

## Next

- Merge E2 into the app (PR #230).
- A stronger network needs labels from a stronger Teacher; see `2026-12-stronger-teacher.md`.
