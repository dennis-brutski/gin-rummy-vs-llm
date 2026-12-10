# LLM Player and Decision Log Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An LLM-backed `Player` (prompt v1 with rules primer, three answer modes, one retry, Greedy fallback), a JSONL decision log that keeps full positions, and a PC command that plays a local GGUF model against a bot.

**Architecture:** Ports and adapters. Package `llm/` (`gin_llm`) holds everything testable: prompt building, reply parsing, `LlmPlayer`, the log. It talks to models only through the `LlmClient` interface, and its tests use a scripted fake. Package `llm_llamadart/` (`gin_llm_llamadart`) is the thin adapter to llamadart plus the PC command; it needs native runtimes and model downloads, so the factory's offline checks only analyze it, and the owner runs it by hand. A Claude adapter (later) is another `LlmClient`.

**Tech Stack:** Dart 3.14, `gin_engine` (path `../engine`), `package:test`; adapter: `llamadart: ^0.27.1`.

**Spec:** `docs/superpowers/specs/2026-12-10-gin-rummy-vs-llm-design.md` (LLM prompt and response, Decision log, Spike findings).

Plan 2 of 4. Builds on plan 1 (`docs/superpowers/plans/2026-12-10-engine-core.md`): uses `Card`, `Action` and its `id`, `GameState`, `PlayerView`, `viewFor`, `legalActions`, `Player`, `Decision`, `GreedyPlayer`, `playGame`, `GameRecord`.

## Global Constraints

- `llm/lib/` has no `dart:io`, no Flutter import and no wall clock: time comes from an injected `DateTime Function() now`, durations from `Stopwatch`.
- The prompt gives **no engine hints**: no deadwood numbers, no meld grouping, no "you can knock". The hand is shown sorted by suit (♣ ♦ ♥ ♠) then rank, as a person holds it; that is the only ordering.
- Legal moves are shown as lettered lines `A) …` in a seeded shuffle; the letter order is logged. Shuffle seed per decision: `gameSeed * 100003 + handNo * 1009 + history.length`.
- `promptVersion` is `'v1'`. Any change to the primer, view text or answer instructions bumps it.
- Answer modes, names fixed (used in logs and settings): `json_action`, `json_reason`, `score`.
- On a reply that does not parse or names no legal move: retry once with the error appended to the prompt; if that fails too, `GreedyPlayer` decides and the log line has `"fallback": true`. A model never stalls or breaks a game.
- Log field names are exactly the spec's: `ts, game_id, hand_no, turn, phase, seat, player_type, model, provider, prompt_version, reasoning, sampling, view, legal, raw_output, reason, action, valid, retry, fallback, error, tokens, latency_ms, cost_usd, seed`, plus `mode`, `legal_order` and `position` (both hands, stock order top last, discard pile). Cards as text (`A♠`), actions as ids.
- On the phone the model runs on the CPU (`ComputeDevice.cpu`); Vulkan and OpenCL are not used (spike findings).

## Review Focus

1. A model that answers with surrounding text (`Sure! {"action": "draw stock"}`) or code fences: the JSON object is still found. → Task 2 test `finds the JSON object inside other text`.
2. A model that names a move in different spacing or case (`Draw Stock`): accepted when it matches a legal id after trimming and lower-casing; anything else is invalid, never guessed. → Task 2 test `matches legal ids loosely but never guesses`.
3. A client that throws (model crashed, out of memory): treated like an invalid reply, retried once, then Greedy. → Task 3 test `client exception falls back to greedy`.
4. Draw-phase prompts while the discard pile is empty can't happen in gin, but a prompt for the first turn's upcard decision must read sensibly: it names the upcard and offers take/pass. → Task 1 test `upcard prompt`.
5. Two LLM seats in one game (spectator mode): each decision is logged with its own seat and model; the game line names both. → Task 4 test `two llm seats log separately`.

---

### Task 1: `gin_llm` package, check script and prompt v1

**Files:**
- Create: `tool/check.sh`, `llm/pubspec.yaml`, `llm/analysis_options.yaml`, `llm/lib/gin_llm.dart`, `llm/lib/src/prompt.dart`, `llm/lib/src/primer.dart`
- Test: `llm/test/prompt_test.dart`

**Interfaces:**
- Consumes: `PlayerView`, `Action`, `Card`, `GameState`, `viewFor`, `legalActions`, `newGame`, `apply` (plan 1).
- Produces:
  - `enum AnswerMode { jsonAction, jsonReason, score }` with `String get wire` (`json_action`, `json_reason`, `score`).
  - `const String promptVersion = 'v1';` and `const String rulesPrimer` (text below).
  - `final class Prompt` with `final String system`, `final String user`, `final List<Action> order` (legal actions in shown order; letter `A` = `order[0]`).
  - `Prompt buildPrompt(PlayerView view, List<Action> legal, {required AnswerMode mode, required int shuffleSeed, String? retryError})`.
  - `int shuffleSeedFor(int gameSeed, PlayerView view)` per Global Constraints.
- `tool/check.sh [get]`: for each of `engine llm llm_llamadart` that has a `pubspec.yaml`: with `get`, run `dart pub get`; without, run `dart analyze --fatal-infos` and, if the package has a `test/` folder, `dart test`. Uses `${DART:-dart}`. Exits non-zero on the first failure. The factory target calls it for setup (`get`, with network) and checks (offline).

`rulesPrimer` (exact text, v1):

```
You are playing gin rummy against one opponent.

Cards: a standard 52-card deck. Ace is low. Card values: ace 1, 2 to 10 face value, jack, queen and king 10 each.

Melds:
- A set is 3 or 4 cards of the same rank, e.g. 6♠ 6♦ 6♣ (a set, not a run).
- A run is 3 or more cards in a row of the same suit, e.g. 4♥ 5♥ 6♥ or 10♣ J♣ Q♣ K♣. A-2-3 of one suit is a run; Q-K-A is not. 7♠ 8♥ 9♠ is not a run: the suits differ.
- A card can be in only one meld at a time.
Deadwood is the total value of the cards that are not in any meld. Lower is better.

A turn: first draw one card, either the top card of the discard pile or the unknown top card of the stock. Then discard one card face up. You may not discard the card you just took from the discard pile.
On the very first turn the face-up card is offered first to the non-dealer, then to the dealer; whoever declines passes.

Ending a hand:
- Knock: if after your discard your deadwood is 10 or less, you may knock. The opponent then lays off cards that fit your melds. If the opponent's deadwood is not higher than yours, they undercut you and score the difference plus 25.
- Gin: if after your discard all 10 cards are in melds, you score 25 plus the opponent's deadwood, and they cannot lay off.
- If only 2 cards remain in the stock and nobody has knocked, the hand is a draw.
Otherwise the knocker scores the difference between the two deadwood totals. The game ends when a player reaches 100 points.

Good play: keep cards that are close to forming melds, throw away high cards that are not, watch which cards your opponent picks up and throws away, and knock when your deadwood is low.
```

View text (user message), exact layout (example):

```
Hand 3. Score: you 34, opponent 52. Game to 100.
Your hand (10): 2♦ 3♦ 4♣ K♣ K♦ J♥ K♥ 6♠ 7♠ 8♠
Top of the discard pile: 9♠ (5 cards in the pile). Stock: 21 cards.
Recent moves, oldest first:
- opponent: draw stock
- opponent: discard 9♠
Your turn: draw.

Legal moves:
A) take discard 9♠
B) draw stock

Reply with JSON: {"action": "<the exact text of one legal move>"}
```

(The hand line sorts by suit then rank: in the example ♣ comes before ♦; write the test against the real sort, not this illustration.) Recent moves: the last 6 history entries, `you` / `opponent`, by action id. Phase line: `Your turn: take or pass the face-up card.` / `draw.` / `discard.` Answer lines: `json_action` as above; `json_reason`: `Reply with JSON: {"reason": "<one or two sentences>", "action": "<the exact text of one legal move>"}`; `score`: `Answer with the letter of your move only.` With `retryError`, append a blank line and `Your last answer was not accepted: <retryError>. Answer again.`

- [ ] **Step 1: Create** `llm/pubspec.yaml` (`name: gin_llm`, sdk `^3.14.0`, dependency `gin_engine: {path: ../engine}`, dev `test`, `lints`), `analysis_options.yaml` as in `engine/`, and `tool/check.sh` (executable). Run `bash tool/check.sh` – expected: engine and llm pass (llm has no tests yet: analyze only).
- [ ] **Step 2: Write the failing tests** in `llm/test/prompt_test.dart`:
  - `system is the primer`: `buildPrompt(...).system == rulesPrimer`.
  - `shows own hand sorted, never the opponent's cards`: for `newGame(5)` at seat 0, the user text contains every card of `hands[0]` in suit-then-rank order and no card of `hands[1]` except the face-up card.
  - `same seed, same order; different seed, other order`: two calls with seed 1 give equal `order`; seeds 1..20 give at least two different orders for a 11-move discard phase.
  - `letters match order`: line `A) <order[0].id>` … present for every legal action, and `order.toSet() == legal.toSet()`.
  - `no engine hints`: the user text has no match for `RegExp(r'\b(deadwood|melds?|runs?|sets?|can knock)\b', caseSensitive: false)` (the primer may use these words; the view may not).
  - `upcard prompt`: in phase upcard the text contains `Your turn: take or pass the face-up card.` and the moves `take upcard <card>` and `pass`.
  - `answer line per mode` and `retry error appended`.
- [ ] **Step 3: Run** `cd llm && dart test` – expected: FAIL.
- [ ] **Step 4: Implement** `primer.dart` and `prompt.dart`.
- [ ] **Step 5: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 6: Commit** `git commit -m "llm: package, check script, prompt v1"`.

### Task 2: LlmClient interface, reply parsing and a scripted fake

**Files:**
- Create: `llm/lib/src/client.dart`, `llm/lib/src/parse.dart`, `llm/test/support/fake_client.dart`
- Test: `llm/test/parse_test.dart`

**Interfaces:**
- Consumes: `Prompt`, `AnswerMode`, `Action`.
- Produces:
  - `final class LlmRequest` with `prompt` (`Prompt`), `mode`, `List<String> choices` (ids in `prompt.order`), `double temperature` (default 0.2), `int seed`, `int maxTokens` (`json_action` 40, `json_reason` 120, `score` 1).
  - `final class LlmReply` with `String raw`, `String? action` (set by `score` clients: the chosen id), `Map<String, double>? probabilities` (id → p, `score` mode), `int? tokensIn`, `int? tokensOut`, `int modelMs`, `String? finishReason`.
  - `abstract interface class LlmClient { String get model; String get provider; Future<LlmReply> complete(LlmRequest request); }`
  - `sealed class Parsed` → `ParsedAction(String id, String? reason)` | `ParseError(String message)`.
  - `Parsed parseReply(LlmReply reply, AnswerMode mode, List<String> legalIds)`.
  - Test support: `FakeLlmClient(List<Object> script)` – returns the script's items in order; a `String` item becomes `LlmReply(raw: item)`, an `LlmReply` is returned as is, an `Exception` is thrown.

- [ ] **Step 1: Write the failing tests:**
  - `plain json`: `{"action": "draw stock"}` → `ParsedAction('draw stock', null)`.
  - `reason and action`: `{"reason": "Keeps the run.", "action": "take discard 9♠"}` → id and reason.
  - `finds the JSON object inside other text`: ``Sure!\n```json\n{"action": "draw stock"}\n``` `` → `draw stock`.
  - `matches legal ids loosely but never guesses`: `Draw Stock ` → `draw stock`; `draw` → `ParseError`; `discard Q♠` when only `discard K♠` is legal → `ParseError` naming the move.
  - `score mode uses reply.action`: reply with `action: 'pass'` → `ParsedAction('pass', null)`; `action` not legal → `ParseError`.
  - `malformed json` → `ParseError` whose message says the reply was not valid JSON.
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement** `client.dart` and `parse.dart` (first `{` to its matching `}`; `jsonDecode`; loose match = trim + lower-case equality against the legal ids).
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 5: Commit** `git commit -m "llm: client interface, reply parsing, fake client"`.

### Task 3: LlmPlayer with retry and Greedy fallback

**Files:**
- Create: `llm/lib/src/llm_player.dart`
- Test: `llm/test/llm_player_test.dart`

**Interfaces:**
- Consumes: `Player`, `Decision`, `PlayerView`, `GreedyPlayer`, `buildPrompt`, `shuffleSeedFor`, `LlmClient`, `LlmRequest`, `parseReply`.
- Produces: `final class LlmPlayer implements Player` – `LlmPlayer({required LlmClient client, required AnswerMode mode, required int gameSeed, double temperature = 0.2})`; `name` = `client.model`. Its `Decision.meta` keys: `model, provider, mode, prompt_version, legal_order` (ids), `raw_output` (last raw), `valid` (first answer accepted), `retry` (bool), `fallback` (bool), `error` (last error or null), `tokens` (`{in, out}` summed), `latency_ms` (`{model, total}`), `sampling` (`{temperature, seed}`), `probabilities` (score mode only). `Decision.reason` = the model's reason (null on fallback).

- [ ] **Step 1: Write the failing tests** (fake client from Task 2):
  - `valid first answer`: `valid true, retry false, fallback false`, action is the legal action with that id.
  - `bad then good`: script `['nonsense', '{"action": "draw stock"}']` → `retry true, fallback false, valid false`, and the second request's prompt contains `Your last answer was not accepted`.
  - `bad twice falls back to greedy`: action equals `GreedyPlayer().decide(...)`'s action, `fallback true`, `error` set.
  - `client exception falls back to greedy`: script `[Exception('oom'), Exception('oom')]` → `fallback true`, error contains `oom`.
  - `never returns an illegal action`: 200 random decisions from `newGame(seed)` positions with a fake answering random strings → every action is in `legal`.
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement** `llm_player.dart`.
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 5: Commit** `git commit -m "llm: LlmPlayer with retry and greedy fallback"`.

### Task 4: Decision log and logged games

**Files:**
- Modify: `engine/lib/src/match.dart` (add an optional observer to `playGame`)
- Create: `llm/lib/src/decision_log.dart`
- Test: `engine/test/invariants_test.dart` (one added test), `llm/test/decision_log_test.dart`

**Interfaces:**
- Consumes: `playGame`, `GameState`, `Decision`, `LlmPlayer` meta keys.
- Produces:
  - Engine: `playGame(players, seed, {int maxHands = 200, void Function(GameState before, int seat, List<Action> legal, Decision decision)? onDecision})` – called after each decision, before `apply`. Existing callers unchanged.
  - `final class DecisionLog` – `DecisionLog({required void Function(String line) write, required DateTime Function() now, required String gameId})`; `void onDecision(GameState before, int seat, List<Action> legal, Decision d)` writes one decision line for players whose `meta` has `model` (LLM seats; bots are not logged); `void onGameEnd(GameRecord r, List<String> playerTypes)` writes one line `{"type":"game", game_id, seed, players, player_types, winner, final_scores, hands}`. Decision lines carry `"type":"decision"` plus every Global Constraints field; `player_type` is `local_llm` for llamadart, the client's provider otherwise; `cost_usd` null.

- [ ] **Step 1: Write the failing tests:**
  - Engine: `onDecision sees every decision before it is applied` – count equals the number of applied actions; `before` has the deciding seat to move.
  - `decision line has the spec's fields`: one fake-LLM decision → JSON with exactly the Global Constraints keys plus `type`; `position.hands` has both hands; `view` has no opponent cards.
  - `bots are not logged`: Greedy vs Greedy writes only the game line.
  - `two llm seats log separately`: two `LlmPlayer`s with fakes named `m0` and `m1` → lines carry `seat` 0/`model` m0 and 1/m1; the game line lists both.
  - `ts comes from the injected clock`.
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement** the engine observer and `decision_log.dart`.
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 5: Commit** `git commit -m "llm: decision log and logged games"`.

### Task 5: llamadart adapter and the PC match command

**Files:**
- Create: `llm_llamadart/pubspec.yaml`, `llm_llamadart/analysis_options.yaml`, `llm_llamadart/lib/gin_llm_llamadart.dart`, `llm_llamadart/lib/src/llamadart_client.dart`, `llm_llamadart/bin/match.dart`, `llm_llamadart/README.md`

**Interfaces:**
- Consumes: `LlmClient`, `LlmRequest`, `LlmReply`, `LlmPlayer`, `DecisionLog`, `GreedyPlayer`, `RandomPlayer`, `playGame`; llamadart `LlamaEngine.load`, `LlamaModel`, `ModelSource.parse`, `ModelParams(contextSize: 4096, device: ComputeDevice.cpu)`, `createStructuredJson` with `LlamaStructuredOutput.jsonSchema` (an `enum` of `request.choices`; `reason` property first in `json_reason`), `chatTemplate` + `tokenize` + `scoreNextToken` over letters `A…` for `score` (renormalise; highest wins; fill `LlmReply.action` and `probabilities`), `enableThinking: false`, `GenerationParams(maxTokens:, temp:)`.
- Produces: `final class LlamadartClient implements LlmClient` – `static Future<LlamadartClient> load(String modelUri)`, `Future<void> dispose()`; `provider` = `llama.cpp`, `model` = the GGUF file name without `.gguf`. CLI: `dart run bin/match.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf --vs greedy --mode json_action --games 20 --seed 1 --out decisions.jsonl` prints wins with a Wilson interval (from `gin_engine`) and mean / p95 seconds per decision.

This package is not unit-tested (the spike validated llamadart; its runtimes and models need the network). Acceptance is analysis in the factory plus one manual run by the owner.

- [ ] **Step 1: Create** the package (`name: gin_llm_llamadart`, deps `gin_engine`, `gin_llm` by path, `llamadart: ^0.27.1`) and the adapter, mirroring `spike/lib/main.dart`'s calls (the owner's machine has it; agents: the calls are listed in Interfaces above).
- [ ] **Step 2: Write** `README.md`: the command above, what the output means, where the log goes, and that the first run downloads the model.
- [ ] **Step 3: Run** `bash tool/check.sh` – expected: all three packages analyze clean; tests pass for `engine` and `llm`.
- [ ] **Step 4: Commit** `git commit -m "llm_llamadart: adapter and PC match command"`.
- [ ] **Step 5 (owner, by hand, not a factory check):** run the README command with 5 games; expected: games finish, `decisions.jsonl` has decision lines with `valid`, `latency_ms` and a game line per game.
