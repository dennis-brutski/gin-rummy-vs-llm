# gin-bot, levels and a short README: design

Date: 2026-12-27. Status: approved by the owner on 2026-12-27. Plan: `docs/superpowers/plans/2026-12-27-gin-bot-and-levels.md`.

## Why

Developers should be able to check on their own PC how strong our bot is, at full strength and with little effort. The first reader in mind is the author of [Gin Against the House](https://github.com/QuinnLott/gin-against-the-house), the strongest other gin bot we found. He tests bots himself with swapped seats and intervals, so he will want to repeat a result, not read a claim.

## Goals

1. One download and one command play our strongest bot against another bot and count the wins.
2. Any bot in any language can take part.
3. The app's bots have names that say how strong they are, with their network and search shown.
4. The main README shows only what a visitor needs first.

## Not goals

- A web version, Windows or macOS builds, Oklahoma gin.
- Taking the luck of the cards out of results (`luck.dart` stays on the spike branch).
- A pull request to his repo. Telling him about the result is the owner's step.
- Keeping old saved games, logs or names working.

## What would make it a failure

- A published number that others cannot repeat, or that belongs to another version than the one they download.
- A result left out because it is worse than hoped.
- Code or networks of others in our repo without a licence that allows it.

## Approaches

| | What | For | Against |
|---|---|---|---|
| A | A program that answers positions with moves | Smallest | He must write a connection before he sees anything |
| **B** | **A plus a match program and a ready connection to his bot** | **A result with one command; includes A** | **More to build and keep working** |
| C | A web page to play against | Nothing to install | Proves little about strength, most work |

The owner picked B.

## Part 1: `gin-bot`

A command in `engine/bin/`, compiled to one program. (The first draft had a package of its own; the native playouts it needs are already in `engine/bin/`.)

```
gin-bot match --vs level1 --games 100
gin-bot match --vs house --games 100              # his `tournament` setting
gin-bot match --vs house:grandmaster --games 100
gin-bot match --vs "python3 my_bot.py" --games 100
gin-bot play --level 3                            # our bot alone, for another program
```

Options of `match`: `--level` (1 to 3, default 3), `--vs`, `--games` (even, default 100), `--seed`, `--jobs` (games at the same time, default all cores), `--record FILE`. With `--record`, finished games are written to the file, and the same command goes on after a stop.

While it runs it prints each finished game with the time so far and the estimated end. At the end:

```
level3 (net1024-r4, 120–1,920 deals) vs house (tournament, dd74715)
100 games, 50 deals played twice with seats swapped
level3 won …  …% [… – …]
time per move: level3 … ms, house … ms
```

### Rules

The rules of the EAAI 2021 contest, as in all our matches so far: to 100 points, 25 for gin, 25 for an undercut, no big gin, knock at 10 or less.

### Fair play

- Each deal is played twice with the seats swapped. The interval is worked out over deals, not games, because the two games of a deal are not independent.
- The other bot never gets the seed of the deals, the stock or our hand.
- A wrong or missing answer (none within 120 seconds) stops the match with an error that shows the seed, the question and the answer. No other move is put in its place.

### Speed

Plain Dart is too slow: about 18 seconds per move on one core (4 moves only, on a busy PC), against 1.8 seconds with native playouts in the spike's matches. `master` has that Rust code too (`engine/bin/native/`, for recording training games), so `gin-bot` uses it, as a library next to the program. The app and `engine/lib/` stay pure Dart.

The two must play alike: a test compares the moves of the native search with those of the engine's `NetSearchPlayer` for the same positions and seeds. With the real networks they are compared by hand before the matches, and the owner decides before anything is published.

### The message format

One JSON object per line over standard input and output, the same in both directions (`--vs "command"` and `play`). One process plays one game.

```json
{"type":"move","handNo":3,"seat":0,"phase":"upcard","hand":["A♦","5♣","…"],"discardPile":["9♦"],"stockCount":31,"scores":[0,29],"takenThisTurn":null,"history":[[1,"pass"]],"legal":["take upcard 9♦","pass"]}
{"move":"pass"}
```

- Moves are the engine's action ids. `legal` lists all of them, so a first bot needs no rules: it can pick one from the list.
- `history` has the moves of this hand. The top of the discard pile is last.
- After each hand comes `{"type":"handOver", …}` with how it ended, the points and both hands if they were shown. It gets no answer. His bot needs it, because it learns from how the opponent knocks.

### The connection to his bot

`engine/bin/house/` has a small Rust program of ours (33 lines in the spike) and a build script. The script fetches his repo at one fixed commit (`dd74715`) and builds our program against it. His code and networks are not copied into our repo and not changed. It needs Rust and git.

### The download

A script builds `gin-bot-linux-x64.tar.gz`: the program, the native library, the networks, `house/` and an example bot. It goes to a GitHub release, together with the app's APK. The owner signs the APK and publishes the release.

## Part 2: levels

| Name | Description | Detail |
|---|---|---|
| Level 1 bot | Plays by instinct: its network looks at the cards once and picks a move. | `net512-r1 · no search · instant` |
| Level 2 bot | Tries its 4 best moves against hands you might hold. | `net512-r1 · Monte Carlo, 60–960 deals · a few seconds` |
| Level 3 bot | Tries its 8 best moves, with a larger network and more hands. | `net1024-r4 · Monte Carlo, 120–1,920 deals · slowest` |

- The network's name says its width and its training round. The files are renamed to match: `neural-bot.bin` (checked: it is `big001`, the first round of learning from the search) to `net512-r1.bin`, `big1024-r4.bin` to `net1024-r4.bin`.
- Ids in saved games, in the log and in `gin-bot`: `level1`, `level2`, `level3`.
- The table shows only the name. The game line in the log gets the network's name as a field of its own.
- A `?` next to the list of bots opens the page **How the bots think**: what a network and its width are, what Monte Carlo search does, what deals are, and which network each level uses. It says deals, not depth: the search always plays to the end of the hand.
- `Strongest` is shown on Level 3 only if it beats Level 2 directly (part 3).

## Part 3: the matches to publish

Played with `gin-bot` on the owner's PC, with seeds fixed beforehand and not used before:

| Level 3 against | Games |
|---|---|
| Gin Against the House, `tournament` | 2,000 |
| Gin Against the House, `grandmaster` | 1,000 |
| Level 2 | 1,000 |

All three are published, whatever comes out, with versions, time per move and the machine. The number of games is not changed after the start. The result against MARJJ (737 of 1,000, 2026-12-26) is listed as played with the spike's program; MARJJ has no licence, so nobody gets its code from us.

Before the long runs, 100 games show how long they will take.

## Part 4: README and docs

The main README, about one screen plus pictures, in this order: one sentence on what it is, three screenshots (play, watch a match, results), **How strong is it?** (the table), **Test it yourself**, **Play it on Android** (APK), **How it works** (four sentences), licence.

| New page | Gets |
|---|---|
| `docs/results.md` | Every opponent, rules, versions, machine, time per move |
| `docs/connect-your-bot.md` | The message format and the example bot |
| `docs/how-it-works.md` | Networks, search, training, language models |
| `docs/development.md` | Building, checks, folders, updating screenshots, copying games from the phone |

Nothing that is in today's README gets lost. The language models get one sentence and a link.

## Order

1. `gin-bot` with the native search and the message format.
2. The connection to his bot.
3. Levels in the app (independent, can run alongside).
4. The matches.
5. README, docs and the release script.
6. The owner: checks the release, makes the repo public, tells him.

## Checks

- Tests: message format there and back, a scripted bot that plays a whole match, a wrong answer, a silent bot, going on from a record, the interval over deals, no hidden cards in a message, native against Dart.
- `tool/check.sh` covers it with the engine's tests. CI has no matches against his bot and no timing limits.
- Before the release: download it into an empty folder and run every command of the README.

## My calls, to check

- Linux only at first, because it can be tested here.
- Results as an interval over deals instead of over games, as he does it.
- 120 seconds as the limit for an answer.
- The APK is part of the release (it was in the README draft).

## Left to the builder

How the engine's search takes the native library, the files of `gin-bot`.
