# The Teacher takes a face-up card only for a meld

Status on 2026-12-18: the new Teacher (#196, PR #198) beats the old one **57.4%** over 2,000 games
and Greedy **73.6%** (the old one: 68.0%), Patient 78.8% (73.6%). The 200,000 training positions and both choosing files are
relabelled with it. c200k-meld, trained on them, is the next model; its games decide.

## The flaw

On the phone, c400k took face-up cards that made no meld (9♥ and 8♣ in one game). The cause was in
the labels, not the model:

- Careful drew by Greedy's rule: take the face-up card if deadwood falls at all. Careful is the
  Teacher's base move and the rule of its playouts. Cautious values (value − 2 × std error) protect
  the base move, so the labels taught those takes.
- The models took such cards 95–96% of the time. The Teacher's own raw values (640 deals, 593
  positions) prefer the stock in 80% of them, by 2.0 points on average.
- More data of the same labels only repeats this: c200k Q4_K_M 70.3%, c200k Q8_0 69.3% and c400k
  Q8_0 68.8% against Greedy (400 games each, seeds from 9,400,000) are level.

## The fix

`carefulTakes` in `engine/lib/src/careful_rules.dart`: take the face-up card only if it joins a meld
and lowers deadwood. Careful's draw and the Teacher's playouts both use it.

Careful with the new rule, 6,000 games each, seeds from 7,000,000: **56.8%** [55.5–58.0] against the
old Careful, 73.5% against Greedy, 66.2% against Patient.

The new Teacher against the old one, 2,000 games (`evaluate.dart`, seeds 1–2,000):

| Seeds | New Teacher wins | Points per game, new – old |
|---|---|---|
| 1–500 | 58.2% [53.8–62.4] | 227 – 186 |
| 501–1,000 | 59.4% [55.0–63.6] | 233 – 186 |
| 1,001–1,500 | 57.2% [52.8–61.5] | 225 – 186 |
| 1,501–2,000 | 54.8% [50.4–59.1] | 222 – 196 |
| **All** | **57.4%** [55.2–59.6] (1,148) | |

The merged code plays exactly like the trial copy: 1,000 Careful–Greedy games and 40 Teacher–Careful
games, about 236,000 moves and 3,305 Teacher values, all identical. The old rule differs there, so
the check can see a change.

## What was tried and not kept

Before relabelling, three other changes were tested, since each would change the labels too:

- **Teacher that values moves by the chance to win the game** (`teacher-win`, #192/#195), against
  the Teacher: 988 of 2,000, **49.4%** [47.2–51.6]. No gain: the Teacher keeps valuing hand points.
- **Careful's discard formula:** new numbers for its terms (per turn 0–50, completing 0–60, horizon
  10–30) gave 49–50.5% against Careful, 6,000 games each. A new term, deadwood points saved by each
  card that joins a meld (weight 8–16), gave **52.1%** ±0.7 against Careful and 72.4% against 71.9%
  against Greedy (20,000 games each, seeds from 7,600,000), at twice the playout time. Below the 53%
  set beforehand: not kept.
- **Knock to win the game** when a knock would end it, 20,000 games each against Careful, seeds from
  7,800,000:

  | Variant | Wins |
  |---|---|
  | No change | 49.3% |
  | Knock to win, deadwood ≤ 10 | 49.6% |
  | ≤ 20 | 49.1% |
  | ≤ 30 | 47.7% |
  | Knock when the opponent has ≥ 90 | 48.5% |
  | Both | 48.4% |

  No gain. c400k declined a game-winning knock in about 60 of 400 games, but lost only 2 of them.

## Relabelling

The Teacher built from master (`label.dart`), with the same deals per position as the first labels
(2026-12-18):

| File | Positions | Deals | Time |
|---|---|---|---|
| `choose-meld.jsonl` | 2,000 | 640 | 7 min 52 s |
| `train-200k-meld.jsonl` | 200,000 | 160 | 3 h 52 min |
| `choose-10k-meld.jsonl` | 10,000 | 640 | 37 min 45 s |

The prompted files (`bin/prompts.dart`) hold the same positions, legal moves and prompts as the old
ones; only `values`, `std_errors` and `teacher` differ. The best cautious move changed in **17.6%**
of the positions, in both files.

| File | SHA-256 |
|---|---|
| `train-200k-meld.prompted.jsonl` | `845332296dd6644742fe6502368620fc3c0d423a40b2e92964d0f344a4388aaf` |
| `choose-meld.prompted.jsonl` | `23c655f9daaf1162f134a7da1c08b327b318c7595c0eac95c5eb080270010b08` |

## The new Teacher against the bots

500 games each, seeds 1–500, the seeds of the first Teacher check
(`docs/training/2026-12-teacher-check.md`), whose numbers are the old Teacher's column.

| Opponent | New Teacher wins | Old Teacher wins | Points per game, new Teacher – bot | Gin, Teacher / bot |
|---|---|---|---|---|
| Greedy | **73.6%** [69.6–77.3] | 68.0% [63.8–71.9] | 272 – 174 | 9.5% / 1.0% |
| Careful | **59.6%** [55.2–63.8] | 63.2% [58.9–67.3] | 241 – 182 | 17.4% / 7.9% |
| Patient | **78.8%** [75.0–82.2] | 73.6% [69.6–77.3] | 284 – 114 | 31.9% / 14.9% |

- **Greedy and Patient:** 5.6 and 5.2 points more than the old Teacher on the same seeds.
- **Careful:** 3.6 points less, but this Careful also takes only for melds, and that alone made it
  win 56.8% against the old Careful. Still clearly beaten.

Log: `train/runs/teacher-meld-vs-bots.log` (not in git).

## c200k-meld against Greedy

Q4_K_M on the GPU, 400 games from seed 9,400,000, the seeds c200k played.

| Model | **Games won** | Hands won | Points per game, model – Greedy | Gin / undercut |
|---|---|---|---|---|
| c200k-meld | **70.0% [65.3–74.3]** (280) | 50.9% [49.2–52.6] | 274 – 197 | 6.6% / 8.1% |
| c200k | 70.3% [65.6–74.5] (281) | 51.1% [49.4–52.8] | 274 – 197 | 7.0% / 7.9% |

Level with c200k: one game apart. No fallbacks; 0.12 s per decision on average. Greedy cannot tell
the two apart, so the head-to-head game decides.

Log: `train/runs/c200k-meld-gpu-vs-greedy.log` (not in git).

## c200k-meld against c200k

Head to head on the GPU, 500 seeds from 9,400,000, each played twice with the seats swapped
(`llm_llamadart/bin/h2h.dart`), 1,000 games.

| | c200k-meld | c200k |
|---|---|---|
| Games won | **523** (52.3% [49.2–55.4]) | 477 |
| Points per game | 226 | 211 |
| Seeds won in both seats | 100 | 77 |

323 seeds were split, one game each. Neither model had a fallback.

c200k-meld is ahead, but not clearly: the interval reaches below 50%, and the seeds won in both seats
(100 of 177) give p ≈ 0.10 in a sign test. It is at least as strong as c200k, and its labels no
longer teach taking cards that make no meld, so it plays the own-games round.

Log: `train/runs/c200k-meld-vs-c200k.log` (not in git).

## c200k-meld on its own positions

Before training on its own games, a check: does the model play its own positions worse than the bot
positions it learned from? `llm_llamadart/bin/own_positions.dart` played c200k-meld Q4_K_M against
Careful and Patient from seed 590,000 and kept 1,000 of its decisions (263 games, at least a fifth
offering a knock or gin). `engine/bin/label.dart` labelled them with 640 deals, the same as the
comparison set `choose-meld.prompted.jsonl`.

| Value lost | Own positions (1,000) | Bot positions (2,000) | Difference |
|---|---|---|---|
| All | 0.91 | 0.88 | +0.03 |
| Draw | 0.28 (441) | 0.31 (1,012) | −0.03 |
| Discard | 1.64 (359) | 1.55 (871) | +0.09 |
| Knock or gin | 0.97 (200) | 0.82 (117) | +0.15 |

- **The mix of decisions doesn't explain the gap.** The own set has more knock or gin decisions
  (20% against 6%). Weighted to the bot set's mix, the own positions still score 0.91.
- **The gap is small.** The model plays its own positions almost as well as the bot positions it
  learned from, so the own-games round can gain little. What gap there is lies in discards and in
  knock or gin; draws are slightly better. Both sets are small and the tool gives no error bars, so
  the knock gap may be noise.
- **The games played while collecting:** 66 of 132 against Careful, 86 of 131 against Patient.
  Too few to rank anything.

Logs: `train/runs/value-lost-own-diag.log`, `train/runs/value-lost-choose-meld.log` (not in git).

## Next

1. **c200k-meld:** c200k's settings on the new labels:

   ```
   uv run train.py --train train-200k-meld.prompted.jsonl --choose choose-meld.prompted.jsonl \
     --lr 3e-4 --temperature 2 --out runs/c200k-meld-lr3e-4-t2
   ```

   Its value lost is measured against the new labels, so it does not compare with c200k's 1.00.
2. **Games:** done (above): level against Greedy, 52.3% head to head.
3. **Own-games round** with c200k-meld: the check above found only 0.03 to gain, so the next
   step is open again.
