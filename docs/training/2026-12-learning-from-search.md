# Learning from the search, rounds 1 to 5 (December 2026)

In a round, the bot plays 18,000 games against itself with a quick search (60 imagined deals per
move) and records the chance to win of every move it played out. A network then learns from these
values (`train/net/learn_from_search.py`). `net512-r1` in the app is round 1, `net1024-r4` round 4.

Wins are without search, over 20,000 games (± 0.7 points). The gain is measured on 1,000 games the
training never saw, in points of win chance per decision the search played out.

| Round, networks 1,024 wide | Gain | Wins | Against |
|---|---|---|---|
| 2 | +0.055 | about 52.5% | its start |
| 3 | +0.027 ± 0.011 | 51.3% | its start |
| 4 | +0.026 ± 0.011 | 50.6% | its start |
| 5 | +0.009 ± 0.011 | 50.3% | its start, round 4 |

Between rounds 3 and 4, the training on the games of rounds 2 and 3 together was the start of round 4
(50.4% against round 3). Round 4 against round 1: 55.1%.

## Why round 5 brought nothing

4,017 decisions of its held-out games, judged again with 2,000 deals per move. Gain over round 4's
network:

| Move picked by | Gain |
|---|---|
| the quick search, as recorded | +0.131 ± 0.029 |
| the best of the raw 60-deal values | +0.107 ± 0.035 |
| a search with 60 to 960 deals | +0.244 ± 0.032 |
| round 5's network | +0.018 ± 0.021 |

So the search still finds better moves, but its 60-deal values are mostly noise: where the best raw
value is another move than the network's, they promise 2.17 points and are worth 0.24. The judge uses
the same guessed hands and the same playouts, so it cannot see errors in those.

Tried from round 4's network, without a proven gain:

| Change | Gain | Wins against round 4 |
|---|---|---|
| the games of rounds 2 to 5 together | +0.012 ± 0.011 | 50.7% |
| learning rate 3e-5 in place of 3e-4 | +0.008 ± 0.008 | 50.0% |

With 8,000 / 17,000 / 35,000 / 71,000 games the gain is −0.009 / +0.004 / +0.009 / +0.012: it seems
to level off. The network that deals the opponent's hands fits round 4's play as well as that of
the network it was trained on, so new games for it are not worth it either.
