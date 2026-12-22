# What seeing the opponent's hand is worth

A Teacher that sees the opponent's real hand wins 90% of games against the normal Teacher
(`2026-12-stronger-teacher.md`). This measures where that gap comes from, decision by decision, and
whether a network can learn from the seeing Teacher's values.

## The real-hand values

`engine/bin/cheat_values.dart` values every legal move of a labelled position again, with the
opponent's real cards in every deal (`TeacherPlayer(opponentHand: …)`): the stock is still shuffled,
so it sees the hand but not the next cards. 160 deals per move. All 300,000 positions of the
640-deal labels (`train-500k-part0…5`, seeds 1,000,000–1,110,349) got these values; they are the
`real_hand_*` columns of the published dataset.

## Where the Teacher loses (part 5, 50,000 positions)

`python net/cheat_sums.py cheat-part5.jsonl`: for each position, the seeing Teacher's value of its
own pick minus its value of the Teacher's pick. The Teacher loses **2.64 points per decision** on
average.

| Kind of decision | Positions | Teacher's move differs | Loss when asked | Share of loss |
|---|---|---|---|---|
| Discard: which card | 16,793 | 47.5% | 3.27 | 41.5% |
| Knock offered: knock or not | 3,240 | 100% | 15.77 | 38.6% |
| Knock offered: which card | 1,146 | 100% | 10.76 | 9.3% |
| Draw: stock or pile | 21,043 | 8.7% | 0.56 | 8.8% |
| Upcard: take or pass | 2,164 | 18.7% | 1.03 | 1.7% |
| Knock offered, same move | 5,614 | 0% | 0 | 0% |

- Knock timing carries nearly 40% of the loss although the two disagree in only 1 position in 15 (1 in 5 offers a knock). Mostly
  the Teacher knocks where the seeing Teacher would wait: 2,851 positions, 16.6 points each; the
  other way round 389 positions, 9.7 points each.
- By stage: early (stock over 20) 42.0%, middle (11–20) 42.4%, late (10 or fewer) 15.6%.

Part of this gap can never be closed by reading play (the opponent's exact cards are not knowable),
so it is an upper bound, not a target.

## Learning from them

Both nets use E's recipe (`2026-12-small-net-spike.md`) on the same 300,000 positions as N-new
(56.9% against Careful); 10,000 games against Careful and Greedy, seed 9,400,000, and games against
the 160-deal Teacher from seed 9,600,000.

| Net | Targets | vs Careful | vs Greedy | vs Teacher |
|---|---|---|---|---|
| C | the real-hand values for every move | 53.6% [52.6–54.6] | 68.5% | 42.7% [37.2–48.3] (300) |
| K | the Teacher's values, with the knock-or-not gap from the real-hand values | **58.4%** [57.4–59.4] | 71.7% | 45.2% (1,000: 452 wins) |

- C is worse everywhere: one real hand per position makes the targets noisy, and they assume
  knowledge the net never has.
- K is the highest so far against Careful, within the noise of E2's 57.7% (it waits longer and goes gin more often: 20.6%), but
  against the Teacher it equals E (45.7%). Waiting longer pays against Careful, not against the
  Teacher.
- So the real-hand values do not close the gap to the Teacher as training targets. They stay useful
  for measuring (as above) and as research data.

Logs: `train/runs/net-cheat.log`, `net-knock.log` and `net-k-vs-teacher-700.log` (not in git).
