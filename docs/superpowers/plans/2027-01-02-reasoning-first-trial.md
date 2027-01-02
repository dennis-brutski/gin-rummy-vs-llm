# Reasoning before the move, the trial: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Find out whether Qwen3.5 0.8B plays better when it writes a checkable worksheet before its move.

**Architecture:** An engine tool lets the best bot play itself and writes each hand as JSON: what a player saw, the facts and win chances of the candidate moves, and the move. Plain Python turns that into the texts of the runs, checks what a model writes and compares runs. A PyTorch script trains and judges one run at a time on the RTX 3080.

**Tech Stack:** Dart (`engine/`), Python 3.12 standard library (`train/gin_train/`), PyTorch and transformers (`train/worksheets.py`). No new package.

**Spec:** `docs/superpowers/specs/2027-01-02-reasoning-first-design.md`

> **Changed on 2027-01-02 after Tasks 1 and 2 were merged:** each move has six facts and a forecast, values are in tenths of a point, and there are about 60,000 training and 4,500 judged decisions. The format below is the new one; Tasks 1 and 2 describe the first version. The reasons are in the spec.

Tasks 1 and 2 are factory issues and don't wait for each other: the format below is their contract. Task 3 needs PyTorch and the second speed test (`train/speed_spike2.py`, branch `spike/train-speed`), which the factory has not. Task 4 needs both PCs. Both are done by hand.

## Global Constraints

- Facts come only from what the player saw (`PlayerView`).
- Training: about 60,000 real decisions, seeds from 7,000,000, 960 deals per candidate. Judging: 4,500 real decisions, seeds from 9,300,000, every legal move on 2,000 deals with other random numbers; the first 500 choose settings, the other 4,000 give the result.
- Win chances are 0 to 1 in files. Values and "win chance lost" are in percentage points.
- Candidates: the network's 2 to 4 best moves, plus knocking when possible.
- Three random seeds per run; the same data and passes for all runs.
- Long runs print the time so far and the time left.
- `app/`, `llm/` and the recorder's files for `learn_from_search.py` do not change.

## The format (Tasks 1 and 2)

One JSON object per line, for each hand and seat with at least one real decision. Cards are rank and suit in letters: `A23456789TJQK` and `cdhs`.

```json
{"seed": 7000000, "hand": 3, "seat": 0, "scores": [24, 41], "steps": [
  {"saw": ["up", "As"]}, {"saw": ["opp", "take"]}, {"saw": ["opp", "9s"]},
  {"do": ["stock"]}, {"saw": ["+", "Kd"]},
  {"do": ["Ks"], "sheet": {
    "hand": ["3c","5d","9c","Td","Kd","9h","Th","Jh","Qh","8s","Ks"],
    "melds": [["9h","Th","Jh","Qh"]], "holds": ["As"],
    "moves": [["Ks"], ["Kd"], ["8s"]],
    "facts": [[45,5,2,0,0,40], [45,5,2,0,0,40], [47,6,4,0,0,41]],
    "forecasts": [[58,15,11], [57,15,11], [55,15,12]],
    "chances": [0.61, 0.60, 0.58]}}]}
```

- `scores`: this seat's first. Lists of cards are in deck order.
- `saw`: `up X` (the upcard, always first), `opp pass`, `opp take`, `opp stock`, `opp X` (its discard), `+ X` (this seat's card from the stock). The move that ends a hand is left out if the opponent made it.
- `do`: `stock`, `take`, `pass`, `X` (discard), `knock X`, `gin X`, `gin` (big gin).
- `sheet`: only at real decisions. `moves` are the candidates, the network's favourite first. `facts` are deadwood, useful cards, danger, cards that let it knock, cards that give gin, and deadwood after the next card. `forecasts` are the percentage of hands won, and the average points when won and when lost. `do` is the candidate with the highest chance, the first one on a tie.
- `judge`: in some sheets of a judging file, `{"moves", "facts", "forecasts", "chances"}` for **every** legal move.

**Real decision:** the discard phase when neither `Gin` nor `BigGin` is legal; the upcard and draw phases when the face-up card may be taken and is one of `completingCards(hand)`. In any other draw the player does not take. Gin is always taken.

**Facts of a move**, with `hand` the cards after it:

- *deadwood:* `deadwoodOf(hand)`.
- *useful:* how many cards of `completingCards(hand)` are in `SeatKnowledge.unseen`.
- *danger:* of the sets of three and runs of three that contain the thrown card, how many have both other cards in `unseen` or `opponentHolds`. 0 to 6.
- *knock, gin, next:* for every card of `unseen` the least deadwood after drawing it and throwing one card: how many cards leave at most 10, how many leave 0, and the average, rounded.
- `knock X`: as the discard of X. `take`: the facts after the best discard that follows, which is the one with the least deadwood, then the most useful cards, then the first in deck order; never the taken card. `stock` and `pass`: the hand as it is, danger 0.

## Review Focus

1. A run is stopped or a file ends in the middle of a line: reading it names the line, and never trains on half a hand (Task 2).
2. The opponent takes a card and throws it again, or takes the upcard: `holds` and danger follow (Task 1).
3. Two players who take each other's discards for ever: the game is left out, the run ends (Task 1).
4. A model writes nonsense, an illegal move, a card twice or no end: it is counted as wrong, and judging goes on (Task 2).
5. The same command with another number of jobs writes the same file (Task 1).

---

### Task 1: Worksheets from the best bot's games (factory issue)

**Files:**
- Create: `engine/lib/src/move_facts.dart`, `engine/bin/record_worksheets.dart`, `engine/bin/src/record_worksheets_command.dart`, `engine/bin/src/worksheet_hand.dart`
- Modify: `engine/bin/src/search_player.dart` (share its candidates and playouts)
- Test: `engine/test/move_facts_test.dart`, `engine/test/worksheet_hand_test.dart`, `engine/test/native_playouts_test.dart`

**Interfaces:**
- Consumes: `SeatKnowledge`, `deadwoodOf`, `completingCards`, `bestMelds`, `RecordingNets.load` (big gin counts as gin for the networks), `WinChances.neural`, `playoutState`, `positionJson`, `reportingErrors`, `number`.
- Produces:

```dart
// move_facts.dart (not exported from gin_engine.dart)
typedef MoveFacts = ({int deadwood, int useful, int danger});
MoveFacts factsAfter(SeatKnowledge seen, Action move);
bool isRealDecision(PlayerView view, List<Action> legal);

// search_player.dart; search() gives the same results as before
List<Action> candidates(SeatKnowledge seen, List<Action> legal, {int least = 1});
/// The chance to win after each of [moves], all on the same [deals].
List<double> chancesAfter(SeatKnowledge seen, List<Action> legal, List<Action> moves, {required int deals, required int seed});

// worksheet_hand.dart
String cardCode(Card card);                 // Th, As
/// Everything one seat saw and did in one hand, as a line of the format.
final class WorksheetHand { /* saw, do, sheet and judge steps; toJson(); bool get hasSheet */ }
```

Command, with `FASTNET` in the environment as for `search_games`:

```
record_worksheets NET GUESSER GAMES FIRST_SEED JOBS OUT.jsonl [JUDGE_EVERY]
```

- Without `JUDGE_EVERY`: 960 deals per candidate. With it, every `JUDGE_EVERY`-th real decision of a game also gets `judge`: all legal moves on 2,000 deals, whose seed differs from that of the 960.
- It also writes `OUT.positions.jsonl`, for today's prompt format: one `positionJson` line per real decision (with `JUDGE_EVERY`: per judged one) with `values` and `std_errors` for every legal move. Values are win chances times 100; a move that was not played out gets the lowest value minus 1000. Errors are 0.
- Both files are in the order of seed, hand, seat (positions: seed, then move), whatever the number of jobs. They are written under a temporary name and renamed at the end.
- After each game it prints the games done, the real decisions, the time so far and the time left.
- A game with more than 150 moves in one hand is left out and counted in the last line.

- [ ] **Step 1: Write the failing tests.** `move_facts_test.dart`:

```dart
// Hand 3c 5d 8s 9c 9h Td Th Jh Qh Kd Ks, pile 9s, the opponent took As.
test('deadwood, useful cards and danger of a discard')   // K♠ (45,5,2), 8♠ (47,6,4), K♦ (45,5,2)
test('a card the opponent holds is not useful, but counts for danger')
test('a knock has the facts of its discard')
test('take: the facts after the best discard, never the taken card')
test('stock and pass: the hand as it is, danger 0')
test('facts do not depend on what the player cannot see') // same view, other hidden cards
test('a draw is real only if the face-up card makes a meld; a discard only without gin')
```

`worksheet_hand_test.dart`, on hands played with scripted moves:

```dart
test('the example of the plan is written exactly like that')
test('the opponent takes the upcard and throws it later: holds is empty again')
test('both pass the upcard, then the first draw is from the stock')
test('the last move of the opponent is left out')
test('each seat sees only its own drawn cards')
```

`native_playouts_test.dart` (skipped without rustc, like its neighbours), with the tiny networks:

```dart
test('record_worksheets writes the same files with 1 and 3 jobs')
test('every sheet has 2 to 4 candidates, or up to 6 with a knock, and the move with the highest chance')
test('judge covers every legal move; its positions file is read by readPositionLines with values')
test('a wrong number of arguments gives the usage and 64')
```

- [ ] **Step 2: Run them.** `bash tool/check.sh test engine/test/move_facts_test.dart` and the others. Expected: FAIL, not defined.
- [ ] **Step 3: Implement.** In `SearchPlayer`, move the two parts out of `search` without changing its order of random numbers; the existing recorder tests must pass unchanged.
- [ ] **Step 4: Run them again.** Expected: PASS.
- [ ] **Step 5: Run `bash tool/check.sh` and commit.**

### Task 2: Texts, checks and comparisons (factory issue)

**Files:**
- Create: `train/gin_train/worksheet.py`, `train/gin_train/compare_runs.py`, `train/compare_worksheets.py`
- Test: `train/tests/worksheet_test.py`, `train/tests/compare_runs_test.py`

**Interfaces:**
- Consumes: the format above; `RANGES` of `gin_train/data.py` for the seeds.
- Produces (standard library only, Python 3.12):

```python
FORMATS = ('move', 'values', 'worksheet')
VOCAB: list[str]      # every word a text can have: 52 cards, '0'..'199', '-1'..'-30', '+', '\n' and the words below

@dataclass
class Piece:
    words: list[str]
    kind: str         # 'given' (not learned), 'word', 'fact', 'value', 'move'

def read_hands(path: str, use: str) -> list[dict]          # use: 'train' or 'choose'; ValueError naming the line
def points(chances: list[float]) -> list[int]              # round(100 * (chance - best)), at least -30; 0 is the best
def render(hand: dict, fmt: str, rng: random.Random, suits: str = 'cdhs') -> list[Piece]
def text(words: list[str]) -> str                          # as people read it: spaces between words, none around '\n'
def move_target(sheet: dict, temperature: float) -> dict[str, float]   # first word of the move -> probability
def prompts(hand: dict, fmt: str, rng: random.Random) -> list[tuple[int, list[str]]]
def read_answer(words: list[str], sheet: dict, fmt: str) -> Answer
def worsen(words: list[str], move: list[str], fact: str) -> list[str]  # fact: 'deadwood' | 'useful' | 'danger'

@dataclass
class Answer:
    move: list[str] | None      # None: no legal move
    lost: float                 # points; for None the worst legal move's
    lines: int                  # fact lines written
    true_lines: int
    values: dict[str, int]      # ' '.join(move) -> value
```

**The text** of the example hand as `worksheet`:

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
Ks 45 5 2
8s 47 6 4
Kd 45 5 2
Ks 0
8s -3
Kd -1
Ks
```

- The first line, `saw` and `you` are `given`. A `do` without a sheet is a `word`. `meld` (one line each), `holds` and the candidates' lines are `fact`. Without melds or held cards: `meld none`, `holds none`.
- `values` leaves the facts out, `move` also the values. The `you` line stays in all three.
- Candidates are in random order by `rng`, the same order in facts and values. Cards on a line go by rank, then suit in the order `cdhs`, after the suits are swapped.
- `suits='hscd'` means clubs become hearts, diamonds spades and so on, everywhere in the hand.
- `move_target` is the softmax of 100 × chance / `temperature` over the candidates, summed by first word (`knock` is one word).
- `prompts` gives, for each sheet with `judge`, its place in `steps` and all words before the answer: earlier sheets are written out correctly, and the last line is `you …`.
- `read_answer` compares with `judge`, so a candidate may be any legal move. A fact line is true only if the whole line is. `lost` is 100 × (the best chance − the move's).
- `worsen` changes that fact of that candidate: deadwood + 20 (at most 99), useful to 0, danger to 6, and cuts the text after the last fact line, so that the values are written again.

**Comparing** (`compare_runs.py`): a run writes `judged.jsonl` with `{"run", "run_seed", "seed", "hand", "seat", "step", "kind", "lost"}` per decision, `kind` one of `draw`, `discard`, `knock`.

```python
def compare(a: list[dict], b: list[dict]) -> Comparison   # mean of b.lost - a.lost, its standard error, the same per run_seed and per kind
```

Average over the run seeds first, then over the decisions; the standard error comes from the means of whole games (`seed`), because decisions of one game are alike. Both must have judged the same decisions, else `ValueError`. `compare_worksheets.py A B [...]` prints each run's mean and each pair's difference, such as `worksheet loses 0.41 ± 0.12 less than move`.

- [ ] **Step 1: Write the failing tests** (`unittest`, as the others in `train/tests/`):

```python
def test_the_example_is_written_exactly(self)            # text(...) equals the block above, for an rng that gives this order
def test_values_and_move_leave_out_facts(self)
def test_every_word_is_in_the_vocabulary(self)           # all formats, all 24 suit orders
def test_swapped_suits_keep_facts_and_values(self)       # only cards change, each card once
def test_half_a_line_and_a_wrong_seed_name_the_line(self)
def test_target_adds_to_one_and_sums_knocks(self)
def test_prompts_end_with_the_hand(self)                 # and contain no word of the answer
def test_a_right_answer_has_only_true_lines(self)        # render, cut, read_answer: lost 0, all lines true
def test_one_wrong_number_makes_one_line_false(self)
def test_nonsense_loses_as_much_as_the_worst_move(self)  # illegal move, a card twice, empty, no end
def test_worsen_changes_one_number_and_cuts_the_values(self)
def test_compare_averages_seeds_and_groups_games(self)   # two games, hand-computed mean and error
def test_compare_refuses_other_decisions(self)
```

- [ ] **Step 2: Run them.** `python3 -B -m unittest discover -s train/tests -p 'worksheet_test.py' -t train`. Expected: FAIL, no module.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run them again.** Expected: PASS.
- [ ] **Step 5: Run `bash tool/check.sh` and commit.**

### Task 2b: What the opponent may want (added 2027-01-02, approved by the owner)

**Files:** `engine/lib/src/opponent_clues.dart`, `engine/bin/read_opponent.dart`, `engine/bin/src/read_opponent_command.dart`, `train/gin_train/worksheet.py`, `train/worksheets.py`, each with its tests.

```
read_opponent GUESSER IN.jsonl OUT.jsonl [JOBS]
```

It plays each recorded hand again from its seed and adds to every sheet: `opponent` (a line for each card thrown: the card, up to three clues or `none`, the chance in percent), `ready`, and `really` (the opponent's true `hand`, the cards it `uses`, whether it is `ready`), which is only for judging. A `judge` gets its own `opponent`. `read_hands` refuses files without them.

- [x] **Step 1: Clues and tool**, with tests: the two examples of the owner, the true cards at every sheet, the same file for any number of jobs, a wrong card stops the run.
- [x] **Step 2: Texts and checks:** the kind `clue`, `true_clues`, chances against the real cards, a chance raised to 95.
- [x] **Step 2b: With help:** `judged-helped.jsonl`, the same decisions with facts and chances filled in; compare it with `judged.jsonl`.
- [x] **Step 3: Add the lines** to all recorded parts when the recording is done.

### Task 3: Train and judge one run (by hand, after the second speed test)

**Files:**
- Create: `train/worksheets.py`
- Modify: `docs/training/windows-rtx-3080.md` (the commands of Task 4)
- Test: `train/worksheets.py --check` (tiny untrained model on the processor)

**Interfaces:**
- Consumes: Task 2; the settings and the exact optimizer of `speed_spike2.py`.
- Produces:

```
uv run worksheets.py --train worksheets.jsonl --choose worksheets-choose.jsonl --format worksheet --lr 1e-5 --seed 1 --out runs/ws/worksheet-1
  [--words letters|own] [--hide 0.25] [--passes 1] [--temperature 2] [--check]
```

`--out` gets the weights, `judged.jsonl` and `run.json` (settings, file hashes, speed, loss, win chance lost on the first 500 and the other 4,000 decisions, true lines, answers to worse facts).

- [x] **Step 1: Choose full training or LoRA** from the output of `speed_spike2.py`, and write the choice and its speed into the spec.
- [ ] **Step 2: Training.** Loss on every word that is not `given`; for `move`, the first word of a real decision's move learns `move_target`. Each pass uses another order of suits. `--words own` gives each word of `VOCAB` one row in a small table that starts as the mean of its pieces in the model's own table.
- [ ] **Step 3: Judging.** Write the answers greedily, prompts of equal length together (no filling up), and only legal words for the move. For `worksheet`, worsen each fact of its favourite once, and once that of its second choice, and count how often that candidate's value falls against the other's.
- [ ] **Step 4: Check.** `--check` trains a few steps and judges 4 decisions. It must show: the loss falls on one repeated batch, answers written together equal answers written alone, and a saved run read again gives the same answers.
- [ ] **Step 5: Run `bash tool/check.sh` and commit.**

### Task 4: The trial (by hand, with the owner)

Recorded 2027-01-02: 700 games with 61,739 decisions to train on, and 100 games with 4,352 judged decisions: 500 choose the settings, 3,852 give the result. `train/trial.py` does Steps 3 to 5.

- [ ] **Step 1: Time it.** Record 5 games on the main PC. Expected: 220 games in at most 2 hours; else tell the owner first.
- [ ] **Step 2: Data.** 700 games from seed 7,000,000, and 100 judging games from seed 9,300,000 with every second decision judged. Read 10 worksheets with the owner.
- [ ] **Step 3: Today's format.** `llm/bin/prompts.dart` on both positions files, then `train.py --values raw --temperature 2 --epochs 1` with seeds 1 to 3. Its value lost is the win chance lost.
- [ ] **Step 4: Settings.** `move` and `worksheet` with three learning rates each, `move` once with `--words letters`. Choose on the first 500 decisions.
- [ ] **Step 5: The runs.** `move`, `values`, `worksheet` and `worksheet --hide 0.25` with seeds 1 to 3.
- [ ] **Step 6: The verdict** against the spec's table, on the other 4,000 decisions, in `docs/training/2027-01-reasoning-first.md`. The owner decides what comes next.

### Task 5: Does the model guess the opponent's cards better than our guess network? (by hand, after Task 4)

The first step towards one strong player from the language model, the guess network and Monte Carlo (#347). The bot plays out guessed hands, so better guesses could make it stronger. Here the bot's strength is no limit: the model learns from the cards the opponent really had.

**Data:** the games of Task 4. A hand's deal depends only on `seed` and `hand`, so the opponent's cards at every decision follow from the recorded moves, with no new games.

**The text:** the hand as in `move`, without worksheets. At each real decision the model writes `opp` and the opponent's cards, in the order of `VOCAB`, each one a card not seen yet. Known cards are given.

- [x] **Step 1: The true cards.** Done by `read_opponent` (Task 2b): `really.hand` of every sheet.
- [ ] **Step 2: The guess network's score.** On the judging games, deal 960 hands per decision with `guess-second/mixed.json`, as the bot does.
- [ ] **Step 3: Train** the model on the training games, with seeds 1 to 3 and the settings of Task 4. The first 500 judged decisions choose the learning rate.
- [ ] **Step 4: Compare** on the same other 4,000 decisions. The model deals 960 hands too, or as many as are practical; then the network deals as many. Report both for all decisions and for those after 10 or more throws:
  - the share of the opponent's unknown cards that a dealt hand has right, on average;
  - the log loss of each unseen card's chance to be in the opponent's hand, taken from the dealt hands.
- [ ] **Step 5: The verdict.** It passes if both are better than the network's by more than 2 standard errors over whole games. Write it into `docs/training/2027-01-reasoning-first.md`.

**If it fails:** the network has learned from far more games. Try once more with more games before stopping; games without search are quick to record.

**If it passes, with a new yes from the owner:** the bot plays out the model's hands, in games against today's best bot on the same deals. Measure the time of a move first.

**Limits:** the opponent in these games is our own bot, so the test does not show how well the model guesses people. Better guesses have not clearly won more games before.
