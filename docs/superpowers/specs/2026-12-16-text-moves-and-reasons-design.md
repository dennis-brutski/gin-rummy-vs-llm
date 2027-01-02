# Design: moves as text, with the model's reason

**Status: DRAFT, not built.** A possible plan for the future, not approved and without a date. Today the
trained model gives no reasons.
**Replaced in part on 2027-01-02:** the owner now wants the reasoning before the move, see
`2027-01-02-reasoning-first-design.md`. That design also corrects what is said here about Ashkboos et al.
Written 2026-12-16 from a brainstorm with the owner. It replaces the reasons proposal first written in PR #167.

## Why

The owner wants two things from the trained Qwen3.5 0.8B:

1. **See the model's reasoning when it is turned on.** With "Show reasoning live" on, the
   app shows the model's own short reason for each move. Reasons are why the project uses a
   language model at all. For move choice alone, a small dedicated network would likely play
   as well (Kelidari et al. 2026; Ruoss et al. 2024) at under 1 MB instead of about 510 MB.
2. **Work in other testbeds.** The model should get a plain description of the game (its 10
   cards, the discard pile, the history) and answer with a move as text, such as
   `discard 9♣`. The testbed only checks that the move is legal. No lettered list of moves,
   and no help from our engine.

Today neither works:
- **No reasons.** Score mode reads letter probabilities and writes no text. Asked for
  reasons (`json_reason`), c100k wrote nonsense and lost both test games: 101 of 170 moves
  were fallbacks, at 2.7 s per decision on the GPU.
- **Tied to our prompt.** The model answers with a letter from a shuffled list of the legal
  moves, written in our own prompt format. A testbed that writes the state differently would
  very likely break it.

Giving a model the legal moves is not cheating: RLCard/PettingZoo gin rummy gives agents a
mask of the legal actions, and Wang et al. 2025 list them in the prompt. The weakness is the
dependence on our format, and that is what this design removes.

## Decisions made with the owner

- **A reason must be true facts that fit the move.** It need not be the actual cause of the
  model's choice; no language model's stated reason proves that. So the reason comes
  **after** the move. Putting it before the move was dropped: for a LoRA model it made
  decisions clearly worse (Ashkboos et al. 2026, arXiv 2611.17072: argmax accuracy about 83% →
  70–74%; not yet checked against the paper), and it is slower.
- **Approach: A + C** (see Approaches): the move is written as text, and training mixes card
  notations.
- **Retraining from the base model is accepted.** All labelled positions carry over.

## Goals

- One model that answers `<move> — <reason>` from a plain description of the game, without
  a list of legal moves.
- In our app: the same strength as the letter model it replaces, no illegal moves, and
  no extra time per move while "Show reasoning live" is off.
- Reasons that state only true facts about the position.

## Non-goals

- Reasons that are proven to cause the move.
- Rules other than ours. The model plays well only under the rules it was trained on.
  A testbed with other rules (for example different gin, undercut or knock scoring) is out
  of scope.
- Languages other than English for reasons.
- Integrating with a specific external testbed. That is a later step; this design only makes
  it possible.

## Anti-goals (a failure even if it works)

- A reason in the app that names a card wrongly (a card the model does not hold, or one the
  opponent did not take).
- The app getting slower for players who leave "Show reasoning live" off.
- Shipping a text model that plays clearly weaker than the letter model it replaces.

## Approaches considered

- **A. Move as text, reason after (chosen).** Prompts carry no lettered list. The answer is
  the move as text, then the reason. Training still aims at all legal moves, weighted by
  the Teacher's cautious values (see Training). In our app, we score each legal move's text
  and pick the best. A foreign testbed lets the model write its move.
- **B. Letters and text in one model.** Train on both formats, half each: the app keeps
  letter mode, and text mode is only for testbeds. Not chosen: harder to train, and the two
  formats may compete in a 0.8B model.
- **C. Several notations (chosen, as an add-on to A).** Mix card notations and a few prompt
  layouts in training, so a new testbed's format is not a shock.
- **Engine-written reasons (dropped).** The app computes the reason itself, and Qwen only
  plays. Then the language model is not needed, which defeats goal 1.

## The answer format

```
discard K♠ — They took the 10♣; I keep the 9♣ and drop the K♠.
```

- **The move** is the engine's action id (`draw stock`, `take discard 9♣`,
  `take upcard 9♣`, `pass`, `discard 9♣`, the knock and gin ids, `big gin`; see
  `engine/lib/src/actions.dart`). Cards in it are written in the notation of the prompt.
- **The separator** ` — ` ends the move; the reason follows.
- **The reason** is one sentence, at most about 25 tokens.
- Prompts give no list of legal moves. The system or user text states the move grammar once,
  for example "Answer with your move, such as `draw stock` or `discard 9♣`, then — and one
  short reason."

## Notations (approach C)

Each training position gets one notation, picked by its seed (so a run can be repeated):

| Notation | Example | Share | Tokens per card (rough) |
|---|---|---|---|
| Suit symbols (the app's own) | `9♣` | about 70% | 1–2 |
| Letters | `9C` | about 15% | 1–2 |
| Words | `9 of clubs` | about 15% | 3–4 |

- **Consistency:** the move in the answer uses the same notation as the prompt.
- **Layouts:** a few prompt layouts (order of the sections, labels such as "Your hand" vs
  "Hand") are mixed the same way. How many is left to the builder; two or three.
- **Cost:** the words notation roughly doubles a prompt's length. That makes training slower
  and those positions slower to answer. The app always uses suit symbols.

## Reasons: written by a new engine tool

The Teacher (`label.dart`) gives values only and writes no text. A new engine tool adds a
reason to every labelled position. It is cheap (milliseconds per position): it reuses the
stored values and plays out no deals.

**Facts available**, all from code that exists:

| Fact | Source | Example |
|---|---|---|
| Cards the opponent surely holds | `knownOpponentCards` (`known_cards.dart`) | "They took the 10♣." |
| How likely a card helps the opponent | `imagineHand` (`opponent_reading.dart`), the 60 weighted guesses | "The 9♣ would likely help them." |
| Own melds and deadwood after the move | `melds.dart` | "Keeps my 7-8-9♥, deadwood 12." |
| Cards that would complete a meld | `melds.dart` | "Two cards make the run." |
| The gap to the second-best move | the stored Teacher values | "About 2 points better than dropping the Q." |
| Knock or not | the knock rule in `careful_rules.dart` | "Deadwood 6 this early, so I knock." |

- **Which fact is the reason:** the one that best separates the labelled move from the
  second-best (a safer discard, lower deadwood, a kept meld chance, a knock).
- **Wording:** fixed templates, a few per kind of fact, chosen by seed.
- **Which move gets the reason:** the move with the highest cautious value, the same move
  the model is most pushed toward.

## Training

- **From the base model** (Qwen3.5 0.8B), with LoRA, the same as the earlier runs.
  Continuing from a letter model's LoRA would not help: it only learned letters.
- **Data:** all labelled positions so far (100k/200k Teacher positions, plus the own-games
  positions), written out again by a new prompt tool in the text format. No new Teacher
  runs: positions store the state and values, not the prompt.
- **Move loss: all legal moves, weighted.** Today's target is softmax(cautious value / T)
  over the letters, T = 2. Training toward the best move alone lost in games (raw 21.8% vs
  cautious 46.5% against Greedy at 20k), so the weighting stays. With text moves, the loss
  becomes the target-weighted sum of the log-likelihoods of each legal move's text.
  - That means scoring about 11 short continuations per discard position.
  - The builder must find an efficient way, for example one batch of all continuations that
    shares the prompt's computation.
- **Reason loss:** the usual next-token loss on the reason, after the best move's text only.
  Its weight relative to the move loss is to be tuned; start with equal weight.
- **Cost:** answers grow from 1 letter to about 20–30 tokens, plus the move scoring. A
  rough guess is 1.5–2× the time per step of the letter runs. Measure it on a small run first.

## Playing

- **In our app and our scripts:**
  - **The move:** the model scores the text of every legal move after the prompt, and the
    highest wins. It never plays an illegal move, and it needs no generation.
  - **The reason:** only while "Show reasoning live" is on. The model then generates the
    reason after the chosen move and ` — `, at most about 30 tokens.
- **The fact check:** before showing a reason, the app checks every card it names against
  the position: in the model's hand, taken by the opponent, or in the discard pile, as the
  sentence says. If a check fails, no reason is shown.
- **In a foreign testbed:** the model generates `<move> — <reason>`. The testbed parses the
  move and checks it is legal. Our own scripts get a mode that does exactly this, so we can
  measure how often the model writes an illegal move without help.
- **Answer modes:** a new mode replaces `score` for text models. Letter models keep `score`
  until a text model replaces them. The names are left to the builder.

## Measuring

On the 2,000 choosing positions (seeds 9,000,000+):
- **Value lost,** reported per notation and per decision kind (draw, discard, knock or gin).
  The yardstick is the letter model trained on the same positions.
- **Illegal moves without help:** the share of generated moves that are not legal. Aim for
  under 2% (SpinGPT reports 1.4%).
- **Reasons:**
  - the share that passes the fact check (aim for 95% or more)
  - tokens and seconds per reason on the GPU
  - the owner reads about 30 and judges whether they sound right

Then 400 games against Greedy on the GPU (seeds 9,400,000+), in our app's scoring mode.
A text model replaces the letter model only if it comes close to the letter model's result
(c100k: 64.5% [59.7–69.0]).

## Order of work

1. **Reason tool:** run it on the 100k positions; the owner reads a sample.
2. **Text prompt tool with notations:** spot-check prompts in all three notations.
3. **Small training run** (for example 20k positions), to measure the time per step, the move
   loss and the illegal-move rate.
4. **Full run** on all data, then measuring as above.
5. **App:** the new answer mode, the reason after the move behind the toggle, and the fact check.

## Constraints

- Seed ranges stay as they are: below 9,000,000 for training, 9,000,000 to 9,499,999 for
  choosing (the games against Greedy use 9,400,000+), and 9,500,000+ kept for the final
  measurement.
- The phone (S24 Ultra) takes about 1 s per move now. Scoring 11 move texts must not be
  much slower than that; measure it early (step 3).
- Training runs on the RTX 3080 (10 GB), like the earlier runs.

## Left to the builder

- Template wording, the number of templates per fact, and the prompt layouts.
- The efficient way to score all legal move texts in training and in play.
- The reason loss weight, if equal weight does not work.
- Names of the new tools, files and answer mode.

## Open points

- **Draw decisions** (upcard, take or draw) have fewer facts than discards; their reason
  templates need thought.
- **Naming the second-best move:** whether the reason should do it ("instead of the Q").
- **Phone speed:** with reasons on, it has to be measured in real play.
- **Testbed rules:** which external testbed to try first, and whether its rules match ours.

## Sources

NotebookLM answers, not yet checked against the papers:
- Ashkboos et al. 2026 (NVIDIA), arXiv 2611.17072: a reason before the answer hurts.
- Wang et al. 2025, arXiv 2509.01328: legal moves listed in the prompt.
- SpinGPT, arXiv 2509.22387: 1.4% illegal moves.
- Ruoss et al. 2024, arXiv 2402.04494: move copying learns legal moves.
- Kelidari et al. 2026, arXiv 2607.06854: RLCard legal action mask; small networks.
