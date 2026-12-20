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

## Next

- `teacher+saved8` against `teacher`, 500 games from seed 1 (running).
- The 500k positions for training wait for that result and for #218.
