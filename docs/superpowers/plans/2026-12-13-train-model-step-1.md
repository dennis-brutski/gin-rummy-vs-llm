# Training a Small Model, Step 1: Prompt v2 and Untrained Baseline

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every model sees all discards and the opponent's known cards, and untrained Qwen3.5 0.8B is measured on the PC and the phone, with and without the rules text.

**Architecture:** `gin_llm` stays the only place that writes prompts. It gains prompt v2 and a short form without the rules text. `match.dart` plays any engine bot. The app's catalog can fix a model's answer mode and prompt form.

**Tech Stack:** Dart 3.14, Flutter, `package:test`, `llamadart` 0.27.1 (already a dependency).

**Spec:** `docs/superpowers/specs/2026-12-13-train-small-model-design.md` (steps 1 and 6, "Order of work" item 1).

Tasks 1–3 are built by the factory, one issue each. Task 4 is done by the owner by hand. All need issue #64 merged (`knownOpponentCards`, `botByName`, `evaluate`).

## Global Constraints

- No hints in the prompt: no deadwood, melds, or whether a knock is wise.
- The prompt never shows a card the player can't know.
- `promptVersion` is `'v2'`; v1 is removed, with no code for old logs or saved games.
- Action ids, the letter shuffle and the three answer lines stay as they are.
- `llm/lib/` has no `dart:io`, no Flutter import and no wall clock.
- No new dependencies.
- Run checks only through `bash tool/check.sh`.

## Review Focus

1. The opponent took a card and threw it away later: it is no longer listed as held. → Task 1, `a card the opponent threw again is not listed`.
2. Any card the player can't know appears in the prompt. → Task 1, `never shows a hidden card`.
3. A mistyped bot name: the command stops before it loads a model. → Task 2, step 5.
4. The model wins a game in which Greedy played a move for it: not a win for the model. → Task 2, `a win with a fallback move does not count`.
5. The app's setting says "With reason", but the model can only answer with letters. → Task 3, `a model with a fixed mode ignores the setting`.

---

### Task 1: Prompt v2 and the short form

**Files:**
- Modify: `llm/lib/src/prompt.dart`, `llm/lib/src/llm_player.dart`, `llm_llamadart/lib/src/llamadart_client.dart`
- Test: `llm/test/prompt_test.dart`, `llm/test/llm_player_test.dart`

**Interfaces:**
- Consumes: `Set<Card> knownOpponentCards(PlayerView view)` from `gin_engine` (#64).
- Produces:
  - `buildPrompt(PlayerView view, List<Action> legal, {required AnswerMode mode, required int shuffleSeed, String? retryError, bool withRules = true})`. With `withRules: false`, `Prompt.system` is `''` and `user` is unchanged.
  - `const String promptVersion = 'v2'` and `String promptVersionFor({required bool withRules})`: `'v2'` or `'v2-short'`.
  - `LlmPlayer({..., bool withRules = true})` with `final bool withRules`. `meta['prompt_version']` is `promptVersionFor(withRules: withRules)`.

The user message of v2. The line about the discard pile changes and the line after it is new; everything else stays:

```
Hand 2. Score: you 14, opponent 31. Game to 100.
Your hand (10): …
Discard pile (5 cards, top card last): K♦ 9♣ 2♠ J♥ 9♠. Stock: 21 cards.
Opponent took and still holds: 4♣ Q♥.
Recent moves, oldest first:
…
```

The known cards are sorted like the hand. With one card: `(1 card, top card last)`. The text for an empty pile stays. With no known card: `Opponent took and still holds: nothing.`

- [ ] **Step 1: Write the failing tests** in `llm/test/prompt_test.dart`. Change the two assertions that pin v1 (`promptVersion`, and the pile line in `view layout`), and add:

```dart
/// Seat 1 has taken the upcard and discarded another card; seat 0 to draw.
GameState _opponentTook(int seed) {
  var s = apply(newGame(seed), const PassUpcard());
  final upcard = s.discardPile.last;
  s = apply(s, TakeUpcard(upcard));
  return apply(s, legalActions(s).whereType<Discard>().first);
}

test('shows the whole discard pile, top card last', () {
  var s = newGame(5);
  s = apply(s, const PassUpcard());
  s = apply(s, const PassUpcard());
  s = apply(s, const DrawStock());
  s = apply(s, legalActions(s).whereType<Discard>().first);
  expect(s.discardPile, hasLength(2));
  expect(
    _prompt(s).user,
    contains(
      'Discard pile (2 cards, top card last): ${s.discardPile.join(' ')}. '
      'Stock: ${s.stock.length} cards.\n',
    ),
  );
});

test('lists a card the opponent took', () {
  final upcard = newGame(5).discardPile.last;
  expect(
    _prompt(_opponentTook(5)).user,
    contains('\nOpponent took and still holds: $upcard.\n'),
  );
});

test('a card the opponent threw again is not listed', () {
  final upcard = newGame(5).discardPile.last;
  var s = _opponentTook(5);
  s = apply(s, const DrawStock());
  s = apply(s, legalActions(s).whereType<Discard>().first);
  s = apply(s, const DrawStock());
  s = apply(s, Discard(upcard));
  expect(
    _prompt(s).user,
    contains('\nOpponent took and still holds: nothing.\n'),
  );
});

test('never shows a hidden card', () {
  for (var seed = 1; seed <= 20; seed++) {
    final random = Random(seed);
    var s = newGame(seed);
    while (s.phase != Phase.handOver && s.phase != Phase.gameOver) {
      final user = _prompt(s).user;
      final known = knownOpponentCards(viewFor(s, s.turn));
      for (final c in [...s.hands[1 - s.turn], ...s.stock]) {
        if (known.contains(c)) continue;
        expect(user, isNot(matches(RegExp('(^|[\\s(])$c(\$|[\\s).,])'))));
      }
      final legal = legalActions(s);
      s = apply(s, legal[random.nextInt(legal.length)]);
    }
  }
});

test('the short form has no rules and the same user message', () {
  final s = newGame(5);
  final v = viewFor(s, s.turn);
  final legal = legalActions(s);
  Prompt build(bool withRules) => buildPrompt(
    v,
    legal,
    mode: AnswerMode.score,
    shuffleSeed: 1,
    withRules: withRules,
  );
  expect(build(false).system, '');
  expect(build(false).user, build(true).user);
  expect(promptVersionFor(withRules: true), 'v2');
  expect(promptVersionFor(withRules: false), 'v2-short');
});
```

  In the existing test `no engine hints`, add `_opponentTook(seed)` to the positions checked. In `llm/test/llm_player_test.dart`, add `the short form is sent and logged`: a player with `withRules: false` sends a request whose `prompt.system` is `''`, and its `meta['prompt_version']` is `'v2-short'`.

- [ ] **Step 2: Run them and see them fail**

  Run: `bash tool/check.sh test llm/test/prompt_test.dart`
  Expected: FAIL, `withRules` and `promptVersionFor` are not defined.

- [ ] **Step 3: Implement** the interfaces above in `prompt.dart` and `llm_player.dart`. The retry after a bad answer uses the same form as the first try.

- [ ] **Step 4: In `LlamadartClient.complete`, leave out the system message when `request.prompt.system` is empty.** An empty system message would still add its markers to the prompt.

- [ ] **Step 5: Run the checks**

  Run: `bash tool/check.sh`
  Expected: PASS in all packages.

- [ ] **Step 6: Commit** with `Show all discards and the opponent's known cards in the prompt`

---

### Task 2: `match.dart` against every bot

**Files:**
- Modify: `engine/lib/gin_engine.dart`, `llm/lib/src/move_stats.dart`, `llm_llamadart/bin/match.dart`, `llm_llamadart/README.md`
- Test: `llm/test/move_stats_test.dart` (create)

**Interfaces:**
- Consumes: `botByName(String name, int seed)`, `botNames`, `evaluate(List<String> players, List<GameRecord> records)` (#64); `LlmPlayer.withRules`, `promptVersionFor` (Task 1).
- Produces:
  - `gin_engine.dart` also exports `src/bots/bot_by_name.dart` and `src/evaluation.dart`.
  - `bool countsAsWin(GameRecord record, int seat, Iterable<DecisionOutcome> outcomes)` in `move_stats.dart`: the seat won, and none of its decisions in that game was a fallback.

- [ ] **Step 1: Write the failing test** `llm/test/move_stats_test.dart`:

```dart
GameRecord _record({required int? winner}) => GameRecord(
  seed: 1,
  players: ['model', 'greedy'],
  winner: winner,
  finalScores: [0, 0],
  hands: 1,
  handResults: const [],
);

void main() {
  const own = DecisionOutcome();
  const fallback = DecisionOutcome(fallback: true);

  test('a win by the model\'s own moves counts', () {
    expect(countsAsWin(_record(winner: 0), 0, [own, own]), isTrue);
  });

  test('a win with a fallback move does not count', () {
    expect(countsAsWin(_record(winner: 0), 0, [own, fallback]), isFalse);
  });

  test('a loss and a game without a winner do not count', () {
    expect(countsAsWin(_record(winner: 1), 0, [own]), isFalse);
    expect(countsAsWin(_record(winner: null), 0, [own]), isFalse);
  });
}
```

- [ ] **Step 2: Run it and see it fail**

  Run: `bash tool/check.sh test llm/test/move_stats_test.dart`
  Expected: FAIL, `countsAsWin` is not defined.

- [ ] **Step 3: Implement `countsAsWin`** and add the two exports.

- [ ] **Step 4: Change `match.dart`:**
  - `--vs <name>` takes every name `botByName` accepts, default `greedy`. Make the bot with `botByName(vs, gameSeed * 2)`. Before loading the model, call it once and treat an `ArgumentError` like any other wrong argument: message, usage, exit code 64. Don't check against `botNames`: #65 adds names with settings, such as `teacher:40:2`.
  - `--rules yes|no`, default `yes`, sets `withRules`. Any other value is a wrong argument.
  - Wins are counted with `countsAsWin`, using only that game's decisions.
  - The summary, with gin and undercut shares and points from `evaluate`:

```
Qwen3.5-0.8B-Q4_K_M (score, prompt v2-short) vs careful: wins 3/20  15.0% [5.2–36.0]
points per game: model 41, careful 240  gin 0.0%  undercut 1.2%
decisions 580  fallbacks 0  games with a fallback, never counted as wins: 0
seconds per decision: mean 0.57  p95 0.70
log: decisions.jsonl
```

- [ ] **Step 5: Run the checks**

  Run: `bash tool/check.sh`
  Expected: PASS. This package is only analyzed there; the owner tries a wrong bot name in Task 4.

- [ ] **Step 6: Update `llm_llamadart/README.md`:** the options table (`--vs`, `--rules`), the example output and what its lines mean.

- [ ] **Step 7: Commit** with `Let a model play every bot in match.dart`

---

### Task 3: Qwen3.5 0.8B in the app

**Files:**
- Modify: `app/lib/src/models/model_catalog.dart`, `app/lib/src/game/game_starter.dart`
- Test: `app/test/models_screen_test.dart`, `app/test/game_starter_test.dart`, `app/test/spectator_test.dart`

**Interfaces:**
- Consumes: `LlmPlayer(mode:, withRules:)` (Task 1).
- Produces: `ModelInfo` gains `final AnswerMode? mode` (null: the app's setting decides) and `final bool withRules` (default `true`). New last entry of `modelCatalog`:

```dart
ModelInfo(
  id: 'qwen3.5-0.8b',
  label: 'Qwen3.5 0.8B',
  uri: 'hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_K_M.gguf',
  approxMb: 530,
  // Too slow with the rules text: llama.cpp reads the whole prompt again for
  // every move with this model.
  mode: AnswerMode.score,
  withRules: false,
),
```

- [ ] **Step 1: Write the failing tests**
  - `models_screen_test.dart`: the catalog test expects five models, with the new one last.
  - `game_starter_test.dart`, in the group `new game`:

```dart
test('a model with a fixed mode ignores the setting', () async {
  final m = modelById('qwen3.5-0.8b')!;
  settings = Settings(mode: AnswerMode.jsonReason);
  final c = _ready(
    await starter(models: FakeModelStore(installed: {m.id})).startGame(m),
  );
  final player = c.seats[1].player as LlmPlayer;
  expect(player.mode, AnswerMode.score);
  expect(player.withRules, isFalse);
});
```

  and in the existing test `a model answers in the mode set when the game starts`, also expect `withRules` to be true.
  - `spectator_test.dart`: `a model that gives no reasons shows its move and time`: after a decision by a model seat with a null `reason` and `latency_ms: {'total': 600}`, the seat's bubble shows `No reason given` and a line with the move and `0.6 s`.

- [ ] **Step 2: Run them and see the first two files fail**

  Run: `bash tool/check.sh test app/test/game_starter_test.dart`
  Expected: FAIL, no model `qwen3.5-0.8b`. The spectator test may pass already: it pins how the screen behaves today.

- [ ] **Step 3: Implement.** `GameStarter` looks up the model of an LLM seat and uses its `mode`, or else the setting, and its `withRules`.

- [ ] **Step 4: Run the checks**

  Run: `bash tool/check.sh`
  Expected: PASS. Fix any test that counted the catalog's models; no other existing test changes.

- [ ] **Step 5: Commit** with `Add Qwen3.5 0.8B to the app, answering with letters`

Don't regenerate the screenshots here: the factory does not push image files. The owner does that in Task 4.

---

### Task 4: The baseline, by hand (the owner)

**Files:**
- Create: `docs/training/2026-12-untrained-baseline.md`
- Modify: `screenshots/*.png`

Seeds from 9,400,000 belong to the range for choosing, never to training or the final result.

- [ ] **Step 1: A wrong bot name stops at once**

  Run in `llm_llamadart/`: `dart run bin/match.dart --model x --vs gredy`
  Expected: a message with the valid names, the usage line, and exit code 64, without loading a model.

- [ ] **Step 2: Play the baseline on the PC,** 100 games each with `--mode score --seed 9400000`, and another `--out` file per run:

| Opponent | `--rules` | Expected time |
|---|---|---|
| greedy | yes | about 2 hours |
| greedy | no | about 30 minutes |
| careful | no | about 30 minutes |
| patient | no | about 30 minutes |

  The times are estimates from two test games per prompt. Expect few wins or none: untrained, the model nearly always chose the letter A.

- [ ] **Step 3: Measure the phone.** Install the app on the S24 Ultra, download Qwen3.5 0.8B and watch one whole match against the Bot. Read the average and p95 seconds per move in Results.

  **Gate:** an average of at most about 1 second. If it is clearly slower, decide before step 2 of the spec whether to switch to Qwen3 0.6B.

- [ ] **Step 4: Regenerate the screenshots** from the repo root: `SCREENSHOTS=1 bash tool/check.sh test app/test/screenshots_test.dart`

- [ ] **Step 5: Write the results file:** for each run the command, the model file's SHA-256, the prompt version and the summary lines, then the phone's numbers. Commit it with the screenshots.

## After this step

Step 2 of the spec (labelled positions) gets its own plan once #65 is merged. Steps 3–5 follow once the Teacher passes its mark.
