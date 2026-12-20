# A stronger Teacher: first results

Results of the cheap tests in `docs/superpowers/specs/2026-12-19-stronger-teacher-design.md`.

## Step 0: c200k-meld against the Teacher

c200k-meld Q4_K_M on the GPU against today's Teacher (`teacher`: 160 deals, margin 2), 300 games in
six `match.dart` runs of 50, seeds 9,400,000–9,400,150. Seeds 9,400,001–9,400,149 were played in
both seats.

| Seeds (start) | Model wins |
|---|---|
| 9,400,000 / 9,400,001 | 20/50, 21/50 |
| 9,400,050 / 9,400,051 | 23/50, 23/50 |
| 9,400,100 / 9,400,101 | 23/50, 14/50 |
| **All** | **124/300, 41.3% [35.9–47.0]** |

- **Seeds won in both seats:** Teacher 41, model 16 (sign test p ≈ 0.001).
- **Points per game:** about 187 for the model and 230 for the Teacher. No fallbacks.

Against Greedy the two looked close (70.0% and 73.6%). Head to head the model gives up about 9
points, so Greedy can't tell them apart. From here on, models are compared against the Teacher, or
against Careful, which takes seconds.

This also changes the bar of the design. It assumed copying loses little; it loses about 9 points.
A new Teacher at 56% would probably give a model that still loses to today's Teacher, so the bar
for relabelling likely needs to be nearer 60%. Copying also has room left: a better copy (more data,
a better network) can gain before the Teacher's own strength is the limit.

Logs: `train/runs/meld-vs-teacher-*.log` (not in git).

## Step 1: Careful's options

The options of #213 (`end<T>`: knock whenever possible once either score reaches T; `saved<W>`:
points saved in the discard value), each 6,000 games against today's Careful, seeds from 7,800,000
(`evaluate.dart --jobs 24`). A variant passes if the lower 95% bound is above 50%.

| Variant | Wins against Careful | Passes |
|---|---|---|
| `careful+end70` | 46.8% [45.5–48.0] | no |
| `careful+end80` | 48.3% [47.0–49.5] | no |
| `careful+end90` | 49.6% [48.3–50.8] | no |
| `careful+saved8` | **52.7% [51.5–54.0]** | **yes** |
| `careful+saved16` | 52.1% [50.9–53.4] | yes |

- **Knocking whenever possible near the end hurts,** and the earlier it starts the more. Careful's
  knock formula already does better than knocking at, say, 95–50.
- **Points saved helps a little,** as in the trial of 2026-12-17 (52.1%). `saved8` goes into the
  Teacher test.

Log: `train/runs/careful-screen.log` (not in git).

## Step 2: changed Teachers against today's

Each against today's Teacher (160 deals, margin 2), with 160 deals itself unless noted
(`evaluate.dart --jobs 24`). The bar was 56%.

| Teacher | Games | Wins | Points | Gin | Undercuts | Time |
|---|---|---|---|---|---|---|
| `teacher+saved8` | 500 | 51.2% [46.8–55.6] | 207 – 204 | 13.6% / 13.6% | 3.6% / 3.2% | 5 h 20 min |
| small network E in the playouts | 300 | 50.7% [45.0–56.3] | 205 – 202 | 18.1% / 14.7% | 4.8% / 3.3% | 67 min |
| 640 deals | 300 | 52.3% [46.7–57.9] | 204 – 195 | 17.8% / 12.5% | 3.3% / 3.2% | 62 min |
| deals by the guessing network (Step 3) | 1,000 | 51.2% [48.1–54.3] | 204 – 210 | 15.5% / 17.0% | 6.4% / 1.6% | 1 h 39 min |
| **sees the opponent's hand** | 300 | **90.0% [86.1–92.9]** | 290 – 93 | 23.3% / 5.7% | 7.5% / 0.4% | 24 min |

The last four started from seed 9,600,000.

- **The first three show no clear gain.** None reaches the bar, though these tests can't rule out a
  gain of a few points. `saved8` also makes labelling about 7 times slower, so it stays out.
- **E in the playouts** (`teacher:160:2+net:<weights.json>`, branch `experiment/teacher-net`)
  replaces Careful in every playout and as the fallback move. E beats Careful in 57.2% of games
  (`2026-12-small-net-spike.md`), but that does not show here. It is 3.8 times slower. The same
  branch makes the network's arithmetic about 20 times faster; without that it would have been
  about 50 times slower.
- **Seeing the opponent's hand** (`teacher-cheat:160`, branch `experiment/cheating-teacher`) is only
  a measurement: the deals use the opponent's real 10 cards in place of imagined ones, with the
  stock still in random order. 90% is a ceiling no fair player can reach, but it shows where the
  room is: the Teacher guesses the opponent's cards with a hand-written rule (`imagineHand`).

Logs: `train/runs/teacher-saved8-vs-teacher.log`, `teacher-net-e-vs-teacher.log`,
`teacher-640-vs-160.log`, `teacher-cheat-vs-teacher.log` (not in git).

## Step 3: a network that guesses the opponent's hand

2026-12-20 and 21, branch `experiment/guess-hand` (throwaway code).

**The network** (`engine/lib/src/hand_guess.dart`, `train/net/train_guess.py`): an MLP, 1,100 → 512
→ 512 → 52, one score per card. The inputs are what the player can see: 21 blocks of 52 cards (own
hand, pile, its top, the opponent's known and the unseen cards, the upcard it passed; what it threw,
refused and took, over the whole hand and per each of its last 3 turns) and 8 numbers. A hand of
the missing cards is as likely as the product of e^score over its cards; training lowers minus the
log of the real hand's chance, computed exactly. `HandDealer` deals by the same formula.

**Data:** the real hands stored in the 640-deal label files, so no new labels. Parts 0–4: 248,590
positions to train, 1,410 (seeds 1,089,000 and up) to pick the epoch; part 5 held out. Suits
swapped at random, 20 epochs, about 4.5 min on the CPU. The real hand became about 30 times likelier
than with random dealing.

**How well it guesses** (`engine/bin/guess_test.dart`, 30 deals per position):

| Deal the hidden cards | Part 5 (2,000 positions): cards right | deadwood | E against the Teacher (6,980): cards right | deadwood |
|---|---|---|---|---|
| at random | 31.1% | 50.8 | 27.7% | 54.2 |
| `imagineHand` (today) | 36.4% | 38.3 | 30.6% | 44.8 |
| network | 42.2% | 33.5 | 35.0% | 41.5 |
| network, then `imagineHand`'s weighting | **44.5%** | **25.7** | **36.7%** | **32.5** |
| real hands | | 27.5 | | 34.8 |

Today's guess deals hands that are too weak. The network with `imagineHand`'s weighting deals hands
about as strong as the real ones, and its gain over random dealing in cards right is about twice
today's.

**In games it barely shows.** `teacher+guess:<weights.json>` takes `imagineHand`'s 60 candidates
from the network. Against today's Teacher, 1,000 games (seeds 9,600,000–9,600,999): **51.2%
[48.1–54.3]**, points 204 – 210. It undercuts more often (6.4% against 1.6%), but no gain shows. The
Teacher that sees the real hand wins 90% because it knows the cards, and because its playouts no
longer treat a guess as known; better guessing reaches little of that.

**As inputs of the small network** (52 more inputs, each card's chance of being in the opponent's
hand) it adds nothing either; see `2026-12-small-net-spike.md`.

Logs: `train/runs/guess-a.train.log`, `guess-a-*.jsonl`, `teacher-guess-vs-teacher.log`,
`teacher-guess-vs-teacher-700.log` (not in git).

## Next

Every change to the Teacher so far (640 deals, E in the playouts, `saved8`, the guess) lands at
50–52% against today's: within the noise. Beating it would take a different kind of search, one
that handles hidden cards properly instead of playing out guessed deals. That is a project of days
with an uncertain result, so it is paused.
