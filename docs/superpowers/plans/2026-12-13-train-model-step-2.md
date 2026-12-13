# Training a Small Model, Step 2: Labelled Positions

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Files of positions, each with the Teacher's value for every legal move and the exact prompt the model sees, plus the number that judges a player on them: value lost.

**Architecture:** The engine plays seeded Careful and Patient games with some random moves, picks positions and labels them with the Teacher (`positions.dart --set train`). A command in `gin_llm` adds the prompt text and letter order to any position file, so Python never builds a prompt. Value lost is computed in the engine; one command measures bots, another (llamadart) a model.

**Tech Stack:** Dart 3.14, `gin_engine`, `gin_llm`, `gin_llm_llamadart`. No new dependencies.

**Spec:** `docs/superpowers/specs/2026-12-13-train-small-model-design.md`, sections "2. Labelled positions", "5. Measuring" and "Testing".

Tasks 1–3 are built by the factory: #77, #78 and #79. Task 1 comes first; 2 and 3 need only Task 1. Task 4 is done by the owner by hand.

## Global Constraints

- Seeds below 9,000,000: training. 9,000,000–9,499,999: choosing. 9,500,000–9,999,999: the final result only. Never mixed.
- Training games: Careful against Patient and Careful against itself; Greedy stays out. About 10% of decisions are a random legal move.
- Kept: decisions with at least two legal moves, duplicates removed, at most 8 per game, at least 20% offering a knock or gin.
- Letters are shuffled per position as in the app (`shuffleSeedFor`).
- The prompt is written only in Dart.
- Same arguments, same file, for any number of `--jobs`.
- No new dependencies. Nobody plays yet: no code for old files or names.

## Review Focus

1. A training run whose games would reach seed 9,000,000 must stop with an error and write nothing, not quietly use choosing seeds. Task 1 tests it.
2. A position read back from its JSON line must give the same prompt the player saw in the game, including the opponent's known cards, which depend on the full history. Task 2 tests it against `LlmPlayer`.
3. `--jobs` must not change the training file, even though the number of games needed is not known in advance. Task 1 tests it.
4. Value lost on a file without Teacher values must stop with a message, not print zeros. Task 3 tests it.
5. The knock-or-gin share is at least 20% even when duplicates are removed. Task 1 tests it on the output.

---

### Task 1: Training positions (engine) — #77

**Files:**
- Modify: `engine/lib/src/actions.dart`, `engine/lib/src/positions.dart`, `engine/bin/positions.dart`, `engine/lib/gin_engine.dart` (export `src/positions.dart`)
- Test: `engine/test/positions_test.dart` (new); `engine/test/evaluation_test.dart` (imports change only)

**Interfaces:**
- Produces:
  - `Action actionFromId(String id)`: the inverse of `Action.id`; throws `FormatException` for an unknown id.
  - `String positionJson(GameState s, List<Action> legal, {int? teacherDeals})`: the line format `positionLine` writes today (same keys and order). `positionLine` becomes a caller of it. The Teacher's seed stays `s.seed`.
  - `GameState stateFromPositionLine(Map<String, Object?> line)`: the state, with its real history, so `viewFor(s, s.turn)` is the player's view.
  - `Future<List<(GameState, List<Action>)>> trainingCandidates(int gameSeed)`: up to 8 decisions with at least two legal moves from the game with that seed, in game order.
  - `List<(GameState, List<Action>)> selectTraining(Iterable<(GameState, List<Action>)> candidates, int count)`: in the given order, drops a position whose view equals an earlier one, keeps a position without a knock or gin only while fewer than `count - (count / 5).ceil()` of those are kept, and stops at `count`.
  - `bool offersKnockOrGin(List<Action> legal)`: any `Knock`, `Gin` or `BigGin`.
  - `List<Player> trainingPlayers(int gameSeed)`: the two players of that game, by seat, each with its random moves; names stay the bots' names.

- [ ] **Step 1: Write the failing tests** in `engine/test/positions_test.dart`:
  - `actionFromId reads every id back`: across 20 seeded games of random moves, `actionFromId(a.id) == a` for every legal action; `actionFromId('nope')` throws a `FormatException`.
  - `a line reads back to its position`: for 20 lines from `trainingCandidates(1..3)` and `positionLine(9000000..9000004)`, `positionJson(stateFromPositionLine(jsonDecode(line)), legal)` equals the line without the Teacher keys, and `legalActions` of the state gives the line's `legal`.
  - `pairings`: the names of `trainingPlayers(seed)` are `[careful, patient]` for seed 4, `[patient, careful]` for 5, `[careful, careful]` for 6 and 7.
  - `candidates`: for seeds 1–20, at most 8 per game, each with at least two legal moves.
  - `random moves`: over the decisions of seeds 1–50, between 5% and 15% differ from what the seat's bot would have played.
  - `selection`: `selectTraining` of the candidates of seeds 1 on, `count` 200: exactly 200, at least 40 with `offersKnockOrGin`, no two with equal views (compare `positionJson` without `seed`).
  - `same file for any number of jobs`: `positions.dart --set train --count 40 --seed 1 --teacher 2` with `--jobs 1` and `--jobs 4` writes the same lines, and those are `positionJson` of `selectTraining(...)` with `teacherDeals: 2`.
  - `seeds are kept apart`: exit 64 with the usage for `--set train --seed 9000000`, `--set eval --seed 1`, `--set eval --seed 9999999 --count 2`, `--set nope`; exit 1, a message naming 9000000 and no file for `--set train --seed 8999999 --count 50`.
- [ ] **Step 2: Run them and see them fail:** `bash tool/check.sh test engine/test/positions_test.dart`
- [ ] **Step 3: Implement.**
  - Games: `gameSeed % 4` is 0: Careful (seat 0) against Patient; 1: Patient against Careful; 2 and 3: Careful against Careful. Each player plays a random legal move in 10% of its decisions with two or more, from a `Random` seeded by the game seed and seat.
  - The 8 decisions are drawn at random (seeded by the game seed) from the game's decisions with at least two legal moves.
  - `positions.dart` gets `--set train|eval`, default `eval` (today's behaviour). `eval` needs all its game seeds in 9,000,000–9,999,999. `train` plays games from `--seed` on in batches across `--jobs` isolates and selects in seed order until `--count` positions are kept, then labels them across the isolates. A game seed of 9,000,000 or more stops it with exit 1 before anything is written. At the end it prints to stderr: games played, positions, and how many offer a knock or gin.
- [ ] **Step 4: Run the checks:** `bash tool/check.sh` passes.
- [ ] **Step 5: Commit** with `Write training positions from Careful and Patient games`

### Task 2: Prompt text in position files (gin_llm) — #78

**Files:**
- Create: `llm/bin/prompts.dart`
- Test: `llm/test/prompts_command_test.dart`

**Interfaces:**
- Consumes: `stateFromPositionLine`, `actionFromId`, `positionJson`, `trainingCandidates` (Task 1); `buildPrompt`, `shuffleSeedFor`, `promptVersionFor` (`gin_llm`).
- Produces: `dart run bin/prompts.dart --in positions.jsonl --out prompted.jsonl`. Each line keeps its keys and gains, at the end: `prompt_version` (`'v2'`), `system` (the rules text), `user`, `letters` (action ids, letter A first). The short form is the same line with `system` left out: its user text is identical.

- [ ] **Step 1: Write the failing tests:**
  - `the prompt is the one LlmPlayer sends`: for 10 decisions from `trainingCandidates(1..2)`, write their `positionJson` lines to a file and run the command. For each, an `LlmPlayer(client: FakeLlmClient(['A']), mode: AnswerMode.score, gameSeed: s.seed)` deciding on `viewFor(s, s.turn)` sends a request whose `prompt.system`, `prompt.user` and `choices` equal the line's `system`, `user` and `letters`.
  - `keeps the input`: the output line without the four new keys equals the input line; `prompt_version` is `'v2'`.
  - `wrong arguments`: no `--in`, no `--out`, or a missing input file: the usage and exit 64.
- [ ] **Step 2: Run them and see them fail:** `bash tool/check.sh test llm/test/prompts_command_test.dart`
- [ ] **Step 3: Implement** the command: each line read back with `stateFromPositionLine`, its prompt from `buildPrompt(view, legal, mode: AnswerMode.score, shuffleSeed: shuffleSeedFor(line['seed'], view))`, with `legal` from the line's ids in their order.
- [ ] **Step 4: Run the checks:** `bash tool/check.sh` passes.
- [ ] **Step 5: Commit** with `Add the prompt text to position files`

### Task 3: Value lost — #79

**Files:**
- Create: `engine/lib/src/value_lost.dart` (exported), `engine/bin/value_lost.dart`, `llm_llamadart/bin/value_lost.dart`
- Modify: `llm_llamadart/README.md`
- Test: `engine/test/value_lost_test.dart`

**Interfaces:**
- Consumes: `stateFromPositionLine` (Task 1), `botByName`.
- Produces:
  - `double valueLost(Map<String, num> values, String played)`: the highest value minus the played move's; `ArgumentError` if `played` has no value.
  - `enum DecisionKind { draw, discard, knockOrGin }` and `DecisionKind decisionKindOf(Phase phase, List<Action> legal)`: `knockOrGin` if `offersKnockOrGin`, else `draw` in the upcard and draw phases, else `discard`.
  - `String valueLostLine(String player, List<(DecisionKind, double)> lost)`: `greedy: value lost 3.41 over 2000 positions | draw 1.20 (812) | discard 4.10 (900) | knock or gin 6.00 (288)`, two decimals, a kind with no positions left out.
  - `dart run bin/value_lost.dart --positions f.jsonl --players greedy,careful [--jobs N]` (engine): one line per player; each bot is `botByName(name, line['seed'])`.
  - `dart run bin/value_lost.dart --model <gguf> --positions f.jsonl [--rules yes|no]` (llamadart): the model in score mode as `LlmPlayer(gameSeed: line['seed'])`; its line, then fallbacks and seconds per decision as `match.dart` prints them. A fallback counts with the value of Greedy's move.

- [ ] **Step 1: Write the failing tests** in `engine/test/value_lost_test.dart`:
  - `on hand-made values`: `valueLost({'a': 3, 'b': -1.5}, 'a') == 0`, `valueLost({'a': 3, 'b': -1.5}, 'b') == 4.5`, `'z'` throws `ArgumentError`.
  - `kinds`: upcard phase with `pass` and `take upcard 5♣` is `draw`; discard phase with two discards is `discard`; with a knock among them, or with `big gin`, `knockOrGin`.
  - `the line`: `valueLostLine('x', [(DecisionKind.draw, 1), (DecisionKind.draw, 2), (DecisionKind.knockOrGin, 6)])` is `x: value lost 3.00 over 3 positions | draw 1.50 (2) | knock or gin 6.00 (1)`.
  - `the Teacher loses nothing against itself`: on a file from `positions.dart --count 5 --seed 9000000 --teacher 5`, `--players teacher:5:0,greedy` prints `teacher:5:0: value lost 0.00 over 5 positions`… first, and the same for `--jobs 1` and `--jobs 3`.
  - `wrong input`: a file without `values` (from `positions.dart` without `--teacher`) prints a message naming the line and exits 64; so do no `--positions` and an unknown player.
- [ ] **Step 2: Run them and see them fail:** `bash tool/check.sh test engine/test/value_lost_test.dart`
- [ ] **Step 3: Implement** the three files. The llamadart command is only analyzed in the checks; write its README section (options, output) like `match.dart`'s.
- [ ] **Step 4: Run the checks:** `bash tool/check.sh` passes.
- [ ] **Step 5: Commit** with `Measure value lost for bots and models`

---

### Task 4: Labels and first numbers, by hand (the owner)

**Files:**
- Create: `docs/training/2026-12-labelled-positions.md`

In `engine/` unless noted. Generated files stay out of git.

- [ ] **Step 1: Time 1,000 training labels:** `time dart run bin/positions.dart --set train --count 1000 --seed 1 --teacher 160 --out train-1k.jsonl`. Multiply by 20 for the next step and by 400 for the largest set.
- [ ] **Step 2: Does the Teacher pass?** `dart run bin/evaluate.dart --players teacher,teacher:160:0,greedy,careful,patient --games 2000 --seed 1`. Time 20 games first. Pass: lower 95% bound above 50% against Greedy, Careful and Patient. `teacher` failing stops the project before step 3; `teacher:160:0` failing while `teacher` passes means step 3 trains on cautious values.
- [ ] **Step 3: 20,000 training positions:** `--set train --count 20000 --seed 1 --teacher 160 --out train-20k.jsonl`.
- [ ] **Step 4: 2,000 positions for choosing:** `--set eval --count 2000 --seed 9000000 --teacher 640 --out choose.jsonl`. The final set (seeds from 9,500,000) waits for step 5.
- [ ] **Step 5: Add the prompts** in `llm/`: `dart run bin/prompts.dart --in ../engine/train-20k.jsonl --out train-20k.prompted.jsonl`, and the same for `choose.jsonl`.
- [ ] **Step 6: Value lost on the choosing positions:** `bin/value_lost.dart --positions choose.jsonl --players greedy,careful,patient`, and in `llm_llamadart/` the untrained model with `--rules no`.
- [ ] **Step 7: Write the results file:** commands, SHA-256 of each file, times, the Teacher's results, the value lost lines and the share of knock or gin positions. Commit it.

## After this step

Step 3 of the spec (training on the RTX 3080 machine) gets its own plan once the Teacher has passed. Labelling the model's own positions belongs to step 4.

Notes for the step 3 plan, from the NotebookLM notebooks (not yet checked against the papers):

- **Shuffle positions before training.** The files list a game's positions next to each other; batches of near-identical, related examples gave Hugging Face loss spikes (SmolLM3).
- **Validation loss ranks models only within one recipe** ("Post-Training Science for SFT", arXiv 2609.01244). The positions for choosing come from Greedy against Careful, not from the training games; that is on purpose, since they are closer to the goal. Whole games against Greedy still decide.
