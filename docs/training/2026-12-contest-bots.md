# The self-play network against outside gin bots

Matches of 2026-12-22. Question: how strong is the self-play network (`net`, 0.67M parameters, the
app's Neural bot) against bots that others wrote?

Short answer: it beat all nine bots by students and research groups that we got running, among them
six of the final eight of the EAAI 2021 Gin Rummy contest and its winner, MARJJ. It lost to Gin
Against the House, a bot of December 2026 that searches at every move.

## Contest bots

| Opponent | Place in the contest | Network's wins | 95% range | Games |
|---|---|---|---|---|
| GinRummyAndTonic | tied for 2nd | 56.5% | 53.4–59.5 | 1,000 |
| MARJJ | 1st | 59.9% | 58.9–60.9 | 10,000 |
| Tonic | out in the groups | 66.2% | 63.2–69.1 | 1,000 |
| Percent20 | 4th | 66.7% | 63.7–69.6 | 1,000 |
| Dynamic | 7th | 67.9% | 64.9–70.7 | 1,000 |
| SIGRA | probably 8th | 68.3% | 62.9–73.3 | 300 |
| DePauw | 6th | 68.7% | 65.8–71.5 | 1,000 |
| SGP_LMGeo_Knock | experimental bot | 75.0% | 69.8–79.6 | 300 |
| Jacob's bot | by a member of the Percent20 team | 78.0% | 73.0–82.3 | 300 |

Not played: the finalists Gettysburg and MyPlayer. For comparison, the Teacher won 59.0%
[55.9–62.0] of 1,000 games against MARJJ, level with the network.

## Gin Against the House

| Opponent | Network's wins | 95% range | Games |
|---|---|---|---|
| [Gin Against the House](https://github.com/QuinnLott/gin-against-the-house), its `tournament` setting | 41.0% | 38.0–44.1 | 1,000 |

It takes about 300 ms per move, the network under 1 ms.

## How it was measured

- The contest's scoring: gin 25, undercut 25, no big gin, first to 100. The app's own rules give
  big gin 31, so these numbers do not carry over to the app exactly.
- Every deal is played twice with the seats swapped. Seed 9,980,000; MARJJ 9,940,000.
- The network is round 120 of the self-play run (`best.json`).
- Contest bots play through `tool/contest/Bridge.java` and `engine/bin/contest_vs.dart`. Their code
  is not in this repo; several have no licence.

## Limits

- Some bots may not be the exact version that was entered: MARJJ's file (v5-1) was uploaded after the
  deadline, GinRummyAndTonic's code was last changed after it, and for DePauw `DePauwPlayer` was
  chosen by its name.
- Two of the wins against Dynamic were forfeits after an illegal move.
- The bots are not told the final melds at the end of a hand, as they were in the contest.
- An earlier Tonic result (78.6%) was wrong: the bridge did not report the scores between hands.

## Weak spot

GinRummyAndTonic, SIGRA and MARJJ undercut the network in 9–10% of all hands. In 1,000 more games
against each of two of them, 20% (GinRummyAndTonic) and 22% (MARJJ) of the network's knocks were
undercut, against 13% when it plays itself. It knocks the same way against everyone, about its fifth
turn with 7 points left. Against MARJJ, which waits for gin, knocks from the fifth turn on cost points
compared with playing on.
