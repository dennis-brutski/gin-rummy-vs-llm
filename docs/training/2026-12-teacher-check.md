# Teacher check: the Teacher against Greedy, Careful and Patient

Date: 2026-12-13 · "Before this can start" in `docs/superpowers/specs/2026-12-13-train-small-model-design.md`

## Setup

- Code: engine as of `d452ccc`, with the Teacher from #76.
- Player: `teacher` = `TeacherPlayer`, 160 deals per decision, margin 2, base move `CarefulPlayer(readsOpponent: false)`.
- Machine: the main PC, AMD Ryzen AI 9 HX PRO 370, on the CPU.
- Seeds 1–500: the training range. Games only, no positions are kept.

```
dart run bin/evaluate.dart --players teacher,greedy,careful,patient --games 500 --seed 1
```

## Result

```
teacher – greedy, 500 games
  teacher  wins 68.0% [63.8–71.9]  avg points 258  gin 8.9%  undercut 7.5%
  greedy   wins 32.0% [28.1–36.2]  avg points 188  gin 1.3%  undercut 1.0%
teacher – careful, 500 games
  teacher  wins 63.2% [58.9–67.3]  avg points 246  gin 21.4%  undercut 1.5%
  careful  wins 36.8% [32.7–41.1]  avg points 176  gin 10.3%  undercut 5.1%
teacher – patient, 500 games
  teacher  wins 73.6% [69.6–77.3]  avg points 272  gin 31.7%  undercut 0.0%
  patient  wins 26.4% [22.7–30.4]  avg points 126  gin 16.9%  undercut 12.3%
greedy – careful, 500 games
  greedy   wins 29.8% [26.0–34.0]  avg points 202  gin 1.4%  undercut 0.5%
  careful  wins 70.2% [66.0–74.0]  avg points 260  gin 5.2%  undercut 14.1%
greedy – patient, 500 games
  greedy   wins 34.4% [30.4–38.7]  avg points 222  gin 2.3%  undercut 0.0%
  patient  wins 65.6% [61.3–69.6]  avg points 234  gin 7.4%  undercut 30.6%
careful – patient, 500 games
  careful  wins 67.0% [62.8–71.0]  avg points 257  gin 30.9%  undercut 0.0%
  patient  wins 33.0% [29.0–37.2]  avg points 152  gin 28.5%  undercut 5.7%
opponents beaten
  teacher  3 of 3
  greedy   0 of 3
  careful  2 of 3
  patient  1 of 3
wall 5427.52 s
```

The Teacher passes: the lower end of every interval is above 50% (63.8%, 58.9%, 69.6%). The 1,500 Teacher games took about 3.6 s each.

## Decisions

- **500 games, not 2,000.** The plan was to add 1,500 games against an opponent whose interval contained 50%. None did, and more games would only narrow intervals that already leave out 50%.
- **Cautious values, no `teacher:160:0` check.** The model learns the values of the Teacher that passed, lowered by 2 × their standard error. With 2,000 games per bot, a difference below about 3 points between margin 2 and margin 0 does not show; a 20-game timing run found them within noise of each other. Raw values are tried only if the trained model falls short.
