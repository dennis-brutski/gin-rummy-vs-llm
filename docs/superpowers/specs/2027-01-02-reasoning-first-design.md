# Design: a model that reasons before its move

**Status: approved by the owner on 2027-01-02; facts that look ahead, the forecast and the run without
cards added the same day with the owner's yes (see What the first games showed).** Plan: `../plans/2027-01-02-reasoning-first-trial.md`.
Written 2027-01-02 from a brainstorm with the owner. It replaces the decision of
`2026-12-16-text-moves-and-reasons-design.md` that a reason comes after the move.

## Why

The owner wants a small language model that learns from our best bot and really reasons: it looks at
the cards it sees, works out what follows, and its move comes from that. Each move may take several
seconds. A text written after the move can only explain it, so the reasoning comes first.

A model cannot read its decision out of its own weights. It can learn to write down what it knows
before it moves, and that text then feeds into the move. Whether it truly does is something we can
test, and this design does.

## Goals

- Before each real decision, Qwen3.5 0.8B writes a short **worksheet**: facts, then what each move is
  worth, then the move.
- Code can check every fact in it.
- We know, by changing facts, whether the values depend on them.
- First a **small trial** that shows whether the worksheet makes the moves better.

## Non-goals

- A stronger player than `big1024-r4`. The values are learned estimates, not a search.
- Free-form thinking, or a whole search written out: the first cannot be checked, the second is too
  long for the phone.
- App changes, a full-size training run and learning from its own games. They come after the trial,
  each with the owner's yes.

## Anti-goals

- Worksheets that look right but have no influence on the move.
- Calling the trial a success because it copies the bot's text well.

## Approaches

- **A. Learn from correct worksheets only.** Simplest, but the model never sees its own mistakes.
- **B. A, then learn from its own games (chosen).** The model plays and writes its own worksheets,
  our code corrects the wrong lines, the bot values the moves again, and the model trains on the
  corrected text. Rewards come last, and only if this is not enough.
- **C. The engine writes the facts, the model only judges.** Facts are always right, but less of the
  reasoning is the model's own.

The owner saw all three and agreed to B, starting with the trial. The trial is the first part of A.

## Terms

- **Real decision:** every discard (or knock) when gin is not possible, and every draw where the
  face-up card would make a meld. About 57% of all decisions in recorded hands. In the others the model takes from
  the stock, passes or goes gin without a worksheet.
- **Win chance lost:** how much lower the chance to win the game is after the chosen move than after
  the best one, in percentage points, by the judge below. Lower is better.

## The text

One text per hand and player, with everything that player saw, in order. Shown here in letters:

```
hand 3 score 24 41
up As
opp take
opp 9s
stock
+ Kd
you 3c 5d 8s 9c 9h Td Th Jh Qh Kd Ks
meld 9h Th Jh Qh
holds As
Ks 45 5 2 0 0 40
8s 47 6 4 0 0 41
Kd 45 5 2 0 0 40
Ks 58 15 11
8s 55 15 12
Kd 57 15 11
Ks 0
8s -30
Kd -10
Ks
```

(The facts are computed from the rules; the forecasts and values are made up.)

1. **Given by the game, not learned:** the score, all visible moves, the card drawn, and the player's
   own hand before each real decision. A player always sees their hand, so this is no hint. It saves
   the model from tracking 11 cards through a long text.
2. **Facts, written by the model:** its melds; cards the opponent surely holds; then one line per
   candidate move with the deadwood after it, how many unseen cards would then complete a meld, and
   how many melds the opponent could still make with the thrown card from cards we have not seen or
   know they hold. Then a look at the next card: how many unseen cards would let it knock, how many
   would give gin, and the average deadwood after it.
3. **Forecasts, written by the model:** per candidate, how the hand ends in the bot's 960 imagined
   deals: the percentage won, the average points when it is won, and when it is lost.
4. **Values, written by the model:** per candidate, the win chance compared with the best, in tenths of
   a point. 0 is the best. All facts and forecasts stand before all values, so a value can use them.
   A value is learned together with its neighbours, and written as the average of what is likely.
5. **The move.** Only legal moves can be written.

Draws use the same form with the candidates `take` and `stock` (or `pass`). The facts of `take` are
those after the best discard that follows. Knocking is a candidate of its own, such as `knock 8s`.

**Candidates** are the 2 to 4 moves the bot's network likes best, plus knocking when it is possible.
They are listed in random order, so that the first line never gives the answer away.

**Tokens:** the recorded text in letters needs about 56 tokens per real decision, and only 9 of the
52 cards are one token. With one token per card, number and word it is 34, before the hand line and
the longer worksheet of this design. The trial uses one token per piece if it learns as well (see
Runs). Our own code then turns tokens into cards for people to read.

## What the first games showed

Measured on 2027-01-02 on 20 recorded games with 1,788 real decisions. A small network chose the move
from the facts alone, tested on games it had not seen:

| What it can use | Win chance lost, points |
|---|---|
| always the lowest deadwood | 0.43 |
| deadwood, useful cards, danger (the first version) | 0.41 ± 0.03 |
| the same and the look at the next card | 0.30 ± 0.02 |
| the bot's network without search, which sees all cards | 0.23 ± 0.02 |

- So the first version gave the model little reason for its move. The facts still do not explain
  everything: the model must also judge from the cards.
- **Whole points are too coarse:** in 32% of the decisions two moves would share the best value. In
  tenths it is 4%.
- **1,500 judged decisions show only gains above about 0.055 points,** 4,000 show 0.035.

## Reading the opponent (approved by the owner on 2027-01-02)

The owner wants honest reasons that a person understands, such as: *"They took Qh and threw Jh, so they
collect queens. I keep my Qs."* So far the worksheet only says which cards the opponent holds, and its
danger number treats a card they took like any card they might have.

**New lines,** after `holds` and before the facts: one for each different card among the candidate
throws, and one for the opponent's whole hand. The chances here are made up:

```
Qs took Qh threw Jh 87
Ks threw Kd 10
8s none 24
ready 35
```

- **Clues:** what the opponent did that bears on this card, at most three: took or threw a card of the
  same rank; took, refused or threw a card of the same suit at most two ranks away; refused the same rank;
  threw a neighbour of a card it took. They come from the visible moves, so code can check every word.
- **Chance:** in how many of 100 hands dealt by the guess network the card would complete a meld.
- **`ready`:** in how many of them the opponent has 10 deadwood points or fewer.

**No other network is needed now.** The guess network teaches the clues' weight, the playing network
and its playouts teach the forecast. The recorded games already hold everything for these lines.

**Are such reasons true?** In 200 recorded games, turns with at least two finished turns of the opponent,
every card in the player's hand, against the cards the opponent really held:

| Clue | It could use the card | For a set |
|---|---|---|
| no clue | 25% | 15% |
| threw the same rank | 10% | 1% |
| took the same rank | 54% | 49% |
| took the same rank, threw a neighbour of that card | 87% | 86% |

The opponent was our own bot. People play differently, and some bluff.

**Do they help the move?** The small network from above, on 17,388 decisions of the same games, tested on
games it had not seen:

| What it can use | Win chance lost, points | Better by |
|---|---|---|
| today's six facts | 0.285 | |
| and melds with cards the opponent took, counted | 0.284 | 0.001 ± 0.003 |
| and the guess network's chance | 0.266 | 0.020 ± 0.004 |
| and the chance and how close it is to knocking | 0.258 | 0.027 ± 0.005 |

So the clue is for understanding and the chance is for the move. The best moves here come from playouts
with the same guess network, so this does not show a gain against real cards.

**Approaches:** only clues (readable, but no weight), only chances (useful, but no why), both (chosen),
or free sentences from a large model (natural, but nobody can check them; perhaps later).

**What the player reads.** Our code turns the lines into sentences. To stay honest:

1. A clue is shown only if it is true; code checks it against the moves.
2. A reason is called the reason for the move only if the model's own value for that move gets clearly
   worse when that line is changed. Otherwise it is shown as an observation.
3. Chances are worded as chances: "probably" from 70%, "unlikely" up to 15%, else no claim.

**Checks added to the trial:** clue lines completely true, at least 95%; the written chances against the
cards the opponent really held, in steps of 10%; and the value of a throw falls when its chance is
raised to 95, in at least 80% of the cases.
Knocks are left out: after a knock the opponent cannot take the card.

**The networks only teach.** When the model plays it writes clues, chances and values itself, and then its
move; our code only bars illegal moves.

**With the networks' help.** The owner expects the best player to be a team: the playing network proposes
the moves, the engine gives the facts, the guess network the chances, and the language model judges them
and moves. Every worksheet run is therefore judged a second time on the same decisions with facts, clues
and chances filled in. It needs no other training and shows what the networks add. Adding playouts as
well, and games against today's best bot, stay with #347. Today's bot already joins two networks and
playouts, so the model must add something new to beat it.

## Data

- **Games:** `big1024-r4` plays itself. Every candidate of every real decision is played out on the
  same 960 imagined deals. 60 deals are not enough: their values turned out to be mostly noise
  (`docs/training/2026-12-learning-from-search.md`).
- **Training:** about 60,000 real decisions, about 700 games, seeds from 7,000,000, one pass. That takes
  as long as three passes over 20,000.
- **Judging:** 4,500 real decisions from other games, seeds from 9,300,000. Every legal move is
  played out on 2,000 deals with other random numbers. 500 of them choose the settings, the other
  4,000 give the result.
- **Where:** the main PC, on the processor. 20 games took 4.5 minutes, so 700 take about 2.5 hours.
- **Suits swapped:** the four suits are equal in gin, and swapping them was the clearest gain for our
  small network. Each pass over the data uses other suits.

## Runs

All training runs on the RTX 3080, with the settings of the second speed test
(`train/speed_spike2.py`, branch `spike/train-speed`).

| Run | What the model writes | Question |
|---|---|---|
| **Move only** | the move | the one to beat |
| **Values only** | values, move | do the facts help? |
| **Worksheet** | facts, values, move | does reasoning help? |
| **Worksheet, partly without cards** | the same; in a quarter of the training texts the cards are left out and the facts given | does it make the values follow the facts? |
| **Today's format** | a letter, with today's prompt and LoRA | does the new text lose anything? |

- The same games, decisions and number of passes for all. "Move only" and "Today's format" learn from
  all candidates' values, as our best runs did, so they get the same knowledge.
- Learning rate: three values for "Move only" and "Worksheet", chosen on the 500 decisions. "Values
  only" takes the worksheet's.
- Three random seeds per run. Earlier runs differed by about 3% from the seed alone.
- **Letters or one token per piece:** one run each of "Move only" first. One token per piece stays
  unless it loses clearly more.
- **Full training, not LoRA** (decided by the second speed test, 2027-01-02). It reaches 82 to 84
  decisions/s with 6.3 GB, LoRA 91 with 9.1 GB; a prompt with a worksheet and LoRA had 14.6. It needs
  exact updates: with plain 16-bit weights and a learning rate of 1e-5, 85% of the weights do not move.
- **One token per piece was slower there:** 64 decisions/s against 85, with LoRA. The cause is not known
  and it was timed once, so the trial times both again.
- **Every format gets the same hands in each step.** Shorter texts would otherwise mean fewer steps.

## Judging

For each of the 4,000 decisions the model gets the recorded hand so far, with the correct earlier
worksheets, and writes its own from there.

1. **Win chance lost,** per run and per kind of decision (draw, discard, knock).
2. **True facts:** the share of fact lines that are completely right.
3. **Do the facts matter?** In the worksheet so far, change one fact of the model's favourite for the
   worse (such as deadwood up, useful cards to 0, or danger to the highest) and let it write the values. Its
   value should fall. The same with a change for another candidate, whose value should then fall
   instead.

Changing the values themselves proves nothing: a move that follows the highest value always flips.

## When the trial passes

| Check | Limit |
|---|---|
| Worksheet loses less than move only | by more than 2 standard errors |
| Worksheet loses less than values only | the same |
| Fact lines completely true | at least 95% |
| The value falls when its fact gets worse | at least 80% |
| Move only against today's format | not clearly worse |

The limits are my proposals.

- **All pass:** go on with B.
- **The first is unclear:** once more with 200,000 decisions.
- **Better than move only, not than values only:** the values help, the facts are decoration. We stop
  and talk about it.
- **No gain, but true facts that matter:** honest reasoning that does not improve play. The owner
  decides whether that is enough.
- **New text worse than today's:** repair the text first.

## After the trial (outline, needs a new yes)

1. Measure a worksheet's time on the S24 Ultra. Limit: 10 seconds a move.
2. 400 games each of "Worksheet" and "Move only" against Greedy. Good values have misled us before:
   a model with lower value lost won 21.8% of its games, another 46.5%.
3. A full-size run, then rounds of playing, correcting and training.
4. The app shows the worksheet in words while "Show reasoning live" is on.

## Guessing the opponent's cards

Added on 2027-01-02 with the owner's yes, right after the trial: does the model guess the opponent's
cards better than our guess network? The owner hopes that the language model makes our best bot
stronger. Playing alone that is very unlikely, but better guesses would help its playouts. The model
reads the whole hand in order, and learns from the real cards, not from the bot's opinion. Task 5 of the
plan has the test. A bot that uses the guesses needs a new yes (#347).

## Left to the builder

- File and tool names, and the exact words of the text.
- How to generate many worksheets at once. This model's layers keep a running state, so filling up
  short texts on the left needs care.
- The number of passes, the same for all runs.

## Risks

- **The facts may not help.** The trial exists to find out.
- **Worksheets only from the bot's games.** In its own games the model reaches other positions and
  makes mistakes early in the text. Step 3 of the outline is for that.
- **The judge shares the bot's guesses** about the opponent's hand, so it cannot see errors in them.
- **One token per piece** drops what the model already knew about these words, and other testbeds
  would need a translator.

## Sources

Read through NotebookLM, not in full:

- [Markovian Transformers](https://arxiv.org/abs/2404.18988): an answer that sees only the reasoning
  depends on it more, mostly at some cost in accuracy. Hence the run partly without cards.
- [Counterfactual Sensitivity](https://arxiv.org/abs/2509.01544): training on changed reasoning made
  answers follow it. Not used: a changed fact would need a new true value.
- [Verifiable Process Supervision](https://arxiv.org/abs/2605.12519): rewarding only good answers made
  reasoning false; checking each claim kept it true.
- [DeepMind board games](https://arxiv.org/abs/2412.12119): a search written as text made play stronger,
  in larger models.
- [Procedure Cloning](https://arxiv.org/abs/2205.10816): copying the expert's steps beat copying only
  its moves.
- [Master Distillation](https://arxiv.org/abs/2603.20510): full training beat LoRA in a 4B chess model.
- [Stop Regressing](https://arxiv.org/abs/2403.03950) (search summary only): learning a value as a
  smoothed distribution over numbers beat learning it as one number.
- [Ashkboos et al.](https://arxiv.org/abs/2611.17072): the earlier design misread it. The drop from 83%
  to 70–74% is for answers scored without writing the reasoning. Written freely, accuracy was about
  level (80.6% against 76–81%).
