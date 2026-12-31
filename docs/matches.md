# Matches against other gin rummy bots

How strong are the app's bots? We let them play against 16 other gin rummy bots, all we found on GitHub and got running. Against each of them, our strongest version that played it won more than half of the games. Only one was close: Gin Against the House.

All matches were played on a PC in December 2026. "±" and the ranges in brackets are 95% intervals.

## Level 3, the strongest bot in the app

| Opponent | Level 3 wins | Games |
|---|---|---|
| [Gin Against the House](https://github.com/QuinnLott/gin-against-the-house), its `tournament` setting: networks and search | **53.6 ± 2.2%** | 2,000 |
| [Florida](https://github.com/mbhaskar1/Gin-Rummy-Research-Challenge): a network that guesses the hand | 67.8 ± 2.6% | 1,000 |
| [MARJJ](https://github.com/aqibahm/MARJJ), winner of the EAAI 2021 contest | 73.7 ± 2.6% | 1,000 |

**About Gin Against the House.** In these 2,000 games its own code dealt the cards, enforced the rules and kept the score. In 1,000 of them the winner of a hand dealt the next one, as in its own rules (52.9 ± 2.7%); in the other 1,000 the deal alternated, as in ours (54.4 ± 2.8%). An earlier match of 1,000 games in our own program gave 58.4 ± 2.8%. We found no fault in either setup, and chance can explain the difference, but the number from its own code is the one to quote.

Level 3 also thought longer: about 1.6 seconds per move, against 0.4. We haven't tested what happens with equal time.

## Level 2's network and search

These matches are from before Level 3. The bot had the move network and search settings of today's Level 2, but partly an older network for guessing hands.

| Opponent | Our bot wins | Games |
|---|---|---|
| Gin Against the House, its strongest setting, `grandmaster` | 53.2% [48.4–58.1] | 400 |
| [gin-rummy-engine](https://github.com/jdh8/gin-rummy-engine), 4,096 deals per move: search without a network | 66.6% [63.6–69.5] | 1,000 |
| [ContaGin](https://github.com/metamorphy/contagin) | 69.3% [63.9–74.3] | 300 |
| [gin-rummy-bot](https://github.com/AlecShelley/gin-rummy-bot), its `v10home` player | 77.3% [72.4–81.6] | 322 |
| [TaylorPlayer](https://github.com/PeterEFrancis/gin-rummy-AI) | 77.3% [72.3–81.7] | 300 |
| The rule-based expert of [arXiv 2607.06854](https://arxiv.org/abs/2607.06854), rebuilt by us | 85.3% [80.9–88.9] | 300 |

The `grandmaster` match was stopped after 400 of 2,000 planned games, too few to say who is stronger. The one against gin-rummy-bot was planned with 1,000 games and stopped too, because that bot is very slow.

## An early network without search

This network is weaker than today's Level 1: it answers at once and never thinks ahead. Most of these opponents were written for the EAAI 2021 contest.

| Opponent | Our network wins | Games |
|---|---|---|
| Gin Against the House, `tournament` | **41.0%** [38.0–44.1] | 1,000 |
| [GinRummyAndTonic](https://github.com/bendstein/Gin-Rummy), tied for 2nd in the contest | 56.5% [53.4–59.5] | 1,000 |
| MARJJ | 59.9% [58.9–60.9] | 10,000 |
| [Tonic](https://github.com/MTU-Tonic/TonicFinal) | 66.2% [63.2–69.1] | 1,000 |
| [Percent20](https://github.com/CTOverton/Agent-TAG) | 66.7% [63.7–69.6] | 1,000 |
| [Dynamic](https://github.com/YuexingHao/GRC) | 67.9% [64.9–70.7] | 1,000 |
| [SIGRA](https://github.com/cudy789/gin-rummy-SIGRA) | 68.3% [62.9–73.3] | 300 |
| [DePauw](https://github.com/MasayukiNagai/GinRummy_EnsemblePlayer) | 68.7% [65.8–71.5] | 1,000 |
| [SGP_LMGeo_Knock](https://github.com/sangttruong/ginrummy) | 75.0% [69.8–79.6] | 300 |
| Another bot from the Percent20 repo, by one of the team | 78.0% [73.0–82.3] | 300 |

It lost clearly to Gin Against the House. Thinking ahead, and later a larger network, turned that around.

## How the matches were played

- Every deal was played twice with the seats swapped, so both bots got the same cards.
- The contest's scoring: first to 100 points, 25 for gin, 25 for an undercut, nothing extra for big gin. The app gives 31 for big gin.
- The other bots play with their own code, which is not in this repo.

## What these numbers don't say

- **It is not a ranking of all gin bots.** We only searched GitHub, and some bots didn't run: the contest's finalist MyPlayer, for example, we couldn't find.
- **Not every bot may be the version its authors would send.** MARJJ's file was uploaded after the contest's deadline, and GinRummyAndTonic was changed after it. TaylorPlayer is a bot by the authors of the finalist Gettysburg, not their contest entry.
- **Our connection may cost a bot something.** The contest bots, for example, were not told the final melds after a hand. Two of the wins against Dynamic were forfeits after an illegal move.
- **It says little about people.** A person plays differently from all of these bots.

If you wrote one of these bots and think it was set up wrongly, please open an issue.

## Repeat it

`gin-bot`, a small program in this repo, plays Level 1, 2 or 3 against Gin Against the House: see [`engine/bin/house/README.md`](../engine/bin/house/README.md). That uses our program as the referee. The other connections and the game logs are not in the repo.
