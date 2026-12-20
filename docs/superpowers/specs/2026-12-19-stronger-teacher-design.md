# A stronger Teacher, so the model can beat today's

Status: approved by the owner, 2026-12-19. Results so far: `docs/training/2026-12-stronger-teacher.md` (step 0 suggests the bar should be nearer 60%).

## Why

The owner wants the model to beat the Teacher in games. A model that copies the Teacher can at best
equal it, and the numbers say c200k-meld is already close:

- c200k-meld wins 70.0% against Greedy, the Teacher 73.6% (different seeds, so rough).
- 400k positions played level with 200k.
- On its own positions the model loses only 0.03 points per decision more than on bot positions
  (`docs/training/2026-12-meld-only-teacher.md`), so the own-games round has little to gain.

So the model needs a stronger teacher to copy. This design finds out cheaply whether one is within
reach, and relabels and retrains only if it is.

## Goals

- A Teacher that beats today's Teacher (`teacher`: 160 deals, margin 2, meld-only taking) by a bar set
  in advance: **at least 56% over the games played, lower 95% bound above 53%**.
- If one passes: relabel the 200k training positions with it, train, and test the new model against
  today's Teacher.

## Non-goals

- Self-play training (idea 3 of #160): about 11 s per model game makes the 100k+ games it needs
  hundreds of hours.
- Looking ahead on the phone at play time: the strength would come from the search, not the LLM.
- Values as the chance to win the game (idea 1 of #160): already built as `teacher-win` (#192/#195),
  745 of 1,500 against the Teacher, no gain.
- Discards that look a turn ahead (Goldstein et al.): sampling opponent hands inside every playout
  would make each Teacher test several times longer. Left out unless the cheap ideas all fail.
- Visible reasons and text moves (draft PR #167): a separate goal. Better labels from here carry over
  to it.

## Anti-goals

- Changing Greedy, Patient, today's Careful or today's Teacher. They are the yardsticks of every
  result so far; the new rules are options, and the defaults play exactly as before.
- Relabelling on a gain that may be noise.

## Approaches considered

- **A. A stronger Teacher, relabel, retrain (chosen).** Each idea is tested in bot games first, which
  need no GPU. Only a passing Teacher costs relabelling and training.
- B. Self-play training on game results: too slow on this hardware (above).
- C. Look-ahead on the phone: works against the experiment of how well an LLM plays itself.

The owner chose A, with a cheap test first and idea 2 of #160 (a stronger playout bot) included.

## The steps

### 0. Baseline: c200k-meld against today's Teacher

300 games: 150 seeds, each played once in each seat. No code needed: `match.dart` puts the model in
seat 0 on even games and seat 1 on odd ones, so two runs whose start seeds differ by one swap the
seats of every shared seed. `match.dart` runs the Teacher on one core, so 300 games in one run
would take 7–11 h; six runs of 50 at once take about 2 h. Each run keeps an even length, so the
seats stay as in one long run. On the 3080 PC, in `llm_llamadart`:

```
for s in 9400000 9400050 9400100 9400001 9400051 9400101; do
  dart run bin/match.dart --model ../train/c200k-meld-Q4_K_M.gguf --vs teacher --mode score \
    --rules no --games 50 --seed $s --device gpu --out ../train/runs/meld-vs-teacher-$s.jsonl \
    > ../train/runs/meld-vs-teacher-$s.log 2>&1 &
done; wait
```

Seeds 9,400,001–9,400,149 are played in both seats; 9,400,000 and 9,400,150 once each, 300 games
in all. The six logs are added up by hand.

This tells how far the model is behind. 300 games give about ±5.6 points, enough to see the gap's
size, not to rank close results.

### 1. Screen the playout ideas on Careful

Careful is the base move of the Teacher and the bot that plays every hand out. The meld-only fix
showed that a stronger Careful makes a stronger Teacher (Careful 56.8%, Teacher 57.4% against their
old selves).

Two ideas, each an option of Careful's rules (the issue below builds them):

- **Knocking near the end of the game.** Careful's knock rule (Maravich, Neller, Neller) ignores the
  game score. Ending the game is worth more than the hand's points, so the option knocks whenever it
  may (deadwood ≤ 10) once either player has at least a set score, counted before the hand. Gin
  still comes first. Thresholds 70, 80 and 90 are screened.
- **Points saved in discards.** The discard value gains a term for the deadwood points each card that
  joins a meld would save, at a set weight. A trial copy on 2026-12-17 gave 52.1% ±0.7 against Careful
  at weight 8–16 and doubled the time per game. Weights 8 and 16 are screened.

Each variant plays 6,000 games against today's Careful (`evaluate.dart`, seeds from 7,800,000). A
variant passes if the lower 95% bound is above 50%. The best of each idea goes on; if both pass, also
the two together.

### 2. Teacher tests

Each candidate plays today's Teacher with `evaluate.dart` on seeds from 1, as the meld-only Teacher
did:

- **Teacher on 640 deals** (`teacher:640`, no code needed): 500 games first. It goes on to 2,000 only
  if it has at least 56% after 500; otherwise it stops there. It can start at once.
- **Teacher with the passing Careful options**, in its base move and its playouts: 2,000 games.
- If both pass: the two together, 2,000 games.

A candidate passes at the bar above. If none passes, the work stops here and the result is
documented.

### 3. Relabel, train, test

Only for the strongest passing Teacher:

- Relabel `train-200k-meld.prompted.jsonl` and the choose set with it (`engine/bin/label.dart`; same
  positions and prompts; 160 or 640 deals as the Teacher uses).
- Train with c200k's settings (lr 3e-4, temperature 2).
- Test the new model against today's Teacher, 1,000 games, 500 seeds in both seats. 300 games would
  not show a win of a few points.

## What gets built

One issue (in GitHub, for the factory): options for Careful's rules, by name.

- A settings value for Careful's rules with two options: knock whenever it may once either score
  reaches a threshold, and the points-saved weight in the discard value. The default (no options)
  plays exactly like today.
- Careful's throw decision gets the game scores; so do the playouts, which today don't know them.
- `CarefulPlayer` and `TeacherPlayer` take the settings; the Teacher uses them for its base move and
  its playouts.
- Names for `evaluate.dart`, `match.dart` and `label.dart`, through `botByName`: options after a `+`,
  for example `careful+end80`, `careful+saved8`, `careful+end80+saved8`, `teacher:640:2+end80`.
- The playouts still play exactly like `CarefulPlayer(readsOpponent: false)` with the same options.

## Time

From past runs, maybe 30% off:

- Step 0: about 2 h in six runs at once.
- Step 1: code half a day; under 1 h per 6,000 Careful games.
- Step 2: 2,000 Teacher games took 5 h 10 min on 2026-12-17 (`train/runs/teacher-new-vs-teacher.log`).
  The 640-deal Teacher costs about 2.5 times that per game: about 3 h for 500 games, 13 h for 2,000.
- Step 3: 4–15 h labelling, about 9 h training, and the final 1,000 games split into runs at once
  like step 0.

If nothing passes: about 2 days of machine time. If something does: 3–4 days.

## Left to the builder

- Where the settings live and how they reach the playouts.
- Exact code of the points-saved term, as long as weight 0 gives today's values.

## Calls made in writing this up (not discussed with the owner)

- Knock thresholds 70/80/90 and points-saved weights 8/16 to screen.
- Careful screen bar: lower 95% bound above 50% over 6,000 games.
- Seeds: 7,800,000 for the Careful screen; 1 on for Teacher games; 9,400,000 for model games.
- Final model test 1,000 games, not 300.
