# Mega bot: a stronger bot than `big001`

Date: 2026-12-25. Agreed with the owner in conversation; the points marked **(my call)** are Claude's.

## Goal and why

The project's goal is the strongest gin player possible, LLM or not. Today's best bot is the network
`big001` with a search on top (`more:60:0:960:15`: 60 to 960 guessed deals per move) and the retrained
guessing network (`guess-second/mixed.json`). The mega bot gathers everything that helped, also the
small gains, and must beat it.

**Done when (my call):** on deals never used before, the mega bot

1. wins clearly more than half of its games against today's best bot, both with search: the low end
   of the 95% range is above 50%, over at least 4,000 games; and
2. is not worse against Gin Against the House (`tournament`) than today's best bot on the same deals.

"No clear gain" is a valid result, and is reported as such.

## Limits

- It must run in the app on the owner's phone (S24 Ultra). Speed is no problem for the owner; today's
  bot takes about 1 s per move. About 6 s for a normal move is fine (owner, 2026-12-25).
- The app's search is pure Dart. The PC tools use Rust. Heavy new parts are written in Rust for the PC;
  what goes into the app has to work there too, with the same moves.
- Owner: think about performance when editing, write Rust where possible. Long runs print their
  progress and an estimated end, and go on after a stop.

## What we know

| Idea | Result |
|---|---|
| Learning from the search, 18,000 games | 56.0% ± 0.7 against the network before it, without search |
| More deals for close moves | +4.0 ± 2.5 points against the House |
| Second learning round, 3,000 games | 50.2–50.6% ± 0.7 against `big001`, not clear |
| Retrained guesses | +0.8 ± 2.6 points, not clear |
| Style fit from the opponent's earlier hands | better guesses against MARJJ, GO_GIN, Florida; worse against ContaGin and the House; never played |
| 8 moves compared instead of 4 | +0.18 against +0.17 per decision, not clear |
| Waiting for gin, second opinion network, `tilt`, real-hand labels | no gain, not repeated |

On held-back games, the second round's 3,000 games gained 0.023 points per decision, the first round's
0.082. If the full round shrinks as much, expect 1 to 2 points without search and about 1 with it.

## Approaches

- **A. Tune the search only.** About a day, little risk, probably a small gain.
- **B. A new network from a full second round, then tune the search. Chosen by the owner.**
- **C. A much larger network by self-play from zero.** Rejected for now: self-play stalled after about
  70 of 300 rounds, and learning from the search then took a network of the same size to 56%. What was
  missing was a better teacher, not size. C would need the search rounds of B anyway.

## Steps

### 1. Size test (running since 2026-12-25)

Networks of width 1,024 and 2,048 learn from the 18,000 games that made `big001`, with its settings.
They start as exact copies of the network `big001` started from, with extra neurons. A third one of
width 512 is the control: training now uses half precision, and it must come out level with `big001`.

Each plays 20,000 games against `big001` without search (± 0.7). `train/runs/size-test/`.

The owner's rule (2026-12-25, in place of a mark of 51.5%): if wider is better, use it, also without proof.

- 1,024 replaces 512: 50.7% against 49.8% for the control, held-back gain 0.172 against 0.159.
- 2,048 replaces 1,024 only if it wins a direct match of 20,000 games: it takes about 2.5 times as long again.

### 2. A score table from our own bot

The search turns points into the chance to win the game with a table made from Careful playing itself
(`WinChances.careful`). Make the same table from the bot's own games: 20,000 games of the network
without search give about 118,000 hands. It comes before the recording, because the recorded values use it.

Check it for truth, not only in matches: on other games, which table's chances fit the real winners
better? Use the new table only if it does.

### 3. Second round

Record 18,000 games of the quick search (60 deals) with the best network of step 1, the retrained
guesses and the table of step 2: about 2.2 h at width 512, longer for a wider one. The quick search
taught more than the strong one for equal time. Train on them, with the last 1,000 games held back.

Pass mark: 20,000 games against the network it started from, low end of the 95% range above 50%.
If it fails, keep the network of step 1.

### 4. Tune the search

One change at a time, against the bot without it, on the same deals:

- up to 8 moves instead of 4;
- up to 1,920 deals instead of 960;
- the style fit, as a new weight for the guessed hands. It is judged against several outside bots,
  because the House plays much like our own bot and hides the effect.

Result, 2026-12-25, 1,432 decisions, gain over today's search per decision: 8 moves +0.049 ± 0.026, up to 1,920
deals +0.023 ± 0.018, both and starting at 120 deals with moves out at 2 errors **+0.090 ± 0.024** (chosen).
Games still have to prove it.

First by the values of a 2,000-deal search on the same decisions (minutes), then by games only for those
that gain there. A change stays if it gains and costs nothing elsewhere; an unclear one stays out,
unless it is free.

### 5. Final match

The finished bot against today's best (4,000 games) and against the House (2,000 games, same deals as
today's best), on fresh deals. Only these games decide.

### 6. The app

The new network, the table and the search settings go into the app by a pull request, and the owner tries
the speed on the phone. Before that: the Dart search makes the same moves as the PC tool on recorded
positions.

## Not part of this

- Self-play from zero (C). It comes back if size clearly helps in step 1.
- A third round, unless the second clearly gains.
- Beating one bot in particular, and reasons in text.
- Playing with the opponent's real cards or anything else a fair player cannot see.
