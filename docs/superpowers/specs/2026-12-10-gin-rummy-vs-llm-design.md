# Gin Rummy vs LLM: Design

Date: 2026-12-10 · Status: approved by the owner

> The first design, kept as it was. Since then the app's own opponents became small neural networks instead of LLMs, and the LLM trained for the app picks moves without giving a reason. The [README](../../../README.md) describes the app as it is now.

## Intent

A mobile gin rummy game where the opponent is a language model running on the phone. It is two things at once:

- **A real game.** It should look polished and modern, play smoothly, and keep turns quick.
- **An experiment.** How well do small LLMs play cards? Compare models against each other, watch how they reason, and later fine-tune a small model on the decisions the app logs.

The LLM is what makes the opponent interesting. A rule-based bot exists too, but as a fallback, test double and benchmark, not as the headline.

The owner is also learning Flutter through this project.

## Goals

1. Play a full gin rummy game (to 100 points) against an on-device LLM on Android (Galaxy S24 Ultra first).
2. Watch two LLMs play each other on the phone (spectator mode), with each move's reasoning shown.
3. See results: win rates, seconds per move, illegal-move rate, per model.
4. Run many model-vs-model games headless on a PC with the same engine and prompt, for benchmarks and training data.
5. Log every AI decision in one format that serves both benchmarking and later fine-tuning.

## Non-goals (for now)

- iPhone build. The architecture must allow it (Flutter, no Android-only logic outside the LLM binding), but it isn't built in v1.
- Playing against Claude. Designed in as another player type (see Players) but built later.
- Online multiplayer, accounts, leaderboards, monetisation.
- Fine-tuning itself. It is the next project (see Training and evaluation); v1 builds what it needs: the teacher, the yardstick, the evaluation runner and a log that keeps full positions.

## Anti-goals (a failure even if it works)

- Turns that feel sluggish or janky: the UI freezes while the model thinks, or nothing shows the opponent is busy.
- An LLM that can make an illegal move, or a game that crashes or stalls because a model gave a bad answer.
- An app that looks like a default Material demo.
- Logs that can't be trusted for comparing models (mixed prompt versions, missing failures).

## Constraints

- Flutter (Dart) for app and engine. Android first.
- On-device inference with GGUF models via llama.cpp through the `llamadart` package (chosen after the spike), on the CPU.
- Test phone: Galaxy S24 Ultra, 12 GB RAM, Snapdragon 8 Gen 3.
- Dev machine: Linux, 54 GB RAM; the headless simulator runs there.

## Approaches considered

| Option | Trade-off |
|---|---|
| **Flutter + llama.cpp binding** *(chosen)* | Draws every pixel itself: the best fit for a polished custom card table, identical on Android and iOS. Owner wants to learn Flutter. Dart engine also runs headless on the PC. Risk: Flutter's llama.cpp bindings are younger than React Native's; the spike settles this. |
| React Native (Expo) + llama.rn | Most mature on-device GGUF binding, TypeScript engine, closest match to HTML design mockups. Owner knows neither framework, so no head start, and it doesn't serve the learning goal. |
| Native Kotlin + LiteRT-LM | Best official Android AI support and performance, but iPhone means a second UI (Swift) or Kotlin Multiplatform. Too much work for "iPhone later". |

## Architecture

```
lib/engine/      pure Dart: cards, deck, melds, deadwood, game state, rules, scoring. No Flutter import, no clock, no I/O.
lib/players/     Player interface + implementations: Human, Bot, LocalLlm, (later) Claude.
lib/llm/         prompt building, response parsing, llama.cpp binding wrapper.
lib/log/         decision log writer (JSONL).
lib/ui/          screens and widgets.
bin/simulate.dart  headless runner (PC): engine + players + llamadart on the PC.
bin/evaluate.dart  evaluation runner: fixed position set + round robin (see Training and evaluation).
```

The engine is a pure function library: `(state, action) → new state`, plus `legalActions(state, seat)`. Randomness comes only from an injected seeded shuffle, so any game can be replayed from its seed and action list.

### Players

```dart
abstract class Player {
  Future<Decision> decide(PlayerView view, List<Action> legal);
}
```

- `PlayerView` is what that seat may see: its own hand, the discard pile, the number of cards left in the stock, the move history, the score. Never the opponent's hand or the stock order.
- The player must return one of `legal`. Any seat can be any player type: human vs LLM, LLM vs LLM, bot vs LLM, bot vs bot.
- `Decision` carries the action plus optional `reason` text and metadata (raw output, timings, tokens) for the log.

**LLM safety net:** the engine never trusts the model. If the answer doesn't parse or isn't in `legal`, retry once (with the error stated). If the retry fails too, the Bot plays that decision and the log marks it `fallback: true`. A model can never break the rules or stall the game.

**Engine bots** (pure Dart, in the engine package, fast enough for millions of decisions on the PC):

- **Random:** a random legal action, except that it always ends the hand when it can (big gin, then gin, then knock). Sanity baseline.
- **Greedy (the yardstick):** the rule-based expert from the 2026 gin rummy study (arXiv 2607.06854): exact meld decomposition (lowest-deadwood arrangement); take the face-up card only if it strictly lowers best deadwood; discard the card that minimises resulting deadwood, highest value on ties; knock as soon as legal; gin when it costs no delay; no opponent modelling. In that study this simple bot beat every trained agent 70–99% of the time. **It is used only to measure, never as a source of training labels.** It is also the LLM fallback, the test double and the default "Bot" opponent in the app.
- **Teacher:** scores **every** legal action with a value, so training gets a ranking and not just one move. Starting point: Greedy's heuristics plus Tonic-style opponent-card estimation and a knock threshold that drops as the hand goes on (EAAI 2021), then determinized rollouts (deal the unseen cards consistently with what this player has seen, play each candidate out with Greedy, average the hand result). The study found plain fair IS-MCTS weak against Greedy (10–26% at 10–120 rollouts), so **the Teacher only counts as a teacher once it beats Greedy clearly in the evaluation runner**; until then it is tuned, not used.

**Claude (later):** another `Player` that calls the Anthropic Messages API with the same prompt and response format. API key entered by the owner and stored in secure storage on the device; personal use only.

### LLM prompt and response

- One prompt template, versioned (`prompt_version` in every log line). The experiment measures how well the model itself plays: **the prompt gives no engine hints** (no deadwood per move, no meld detection, no "you can knock"). Content:
  1. A thorough **rules primer** first, as the system message: card values, what sets and runs are (with examples and counter-examples, e.g. 6♠ 6♦ 6♣ is a set, not a run), deadwood, drawing, discarding, knocking, gin, lay-offs, scoring, and basic goals. It sits at the start so llamadart's prompt-prefix reuse caches it across decisions.
  2. The player's view: its own hand, top of the discard pile, stock count, recent moves, score.
  3. The legal actions (legality is not a hint, it's the answer space), in shuffled order.
  4. The required response format.
- Response: JSON `{"reason": "<one or two sentences>", "action": "<legal action>"}`, reason first, enforced with llamadart `createStructuredJson` and an `enum` of the legal actions, so the output always parses and is legal. Third mode: next-token scoring over lettered actions (no reason, gives per-move probabilities).
- The order of legal actions is shuffled per prompt (seeded) and logged, to avoid position bias.
- Reasoning can be turned off per player (`action` only) to measure what it costs in time and play quality.
- Each turn is two decisions: draw (stock or discard), then discard / knock / gin. They can't be merged, because the drawn card is only known after the draw.

## Game rules (standard gin rummy, owner's call to change)

- 2 players, 52 cards, 10 cards each. Ace is low (A-2-3 is a run, Q-K-A is not). Face cards count 10, ace 1, others pip value.
- Melds: sets of 3–4 of a kind, runs of 3+ in one suit.
- First turn: the non-dealer may take the upcard; if they decline, the dealer may; if both decline, the non-dealer draws from the stock.
- Knock when deadwood ≤ 10. Gin = 0 deadwood: bonus 25, defender may not lay off. Big gin (all 11 cards melded after the draw) = bonus 31.
- On a knock the defender lays off onto the knocker's melds. Undercut (defender's deadwood ≤ knocker's): defender scores the difference + 25.
- If only 2 cards remain in the stock and no one has knocked, the hand is a draw (no score).
- After 20 turns in a row in which nobody drew from the stock, counted over both players, the hand is also a draw (no score). Taking the discard or the upcard counts as such a turn; passing the upcard does not. A knock or gin on the 20th turn still counts.
- Game to 100. Game bonus 100, plus 25 per hand won ("box"). Shutout bonuses: none in v1.
- Meld arrangement for scoring is computed by the engine (the arrangement with minimum deadwood). A human may choose another one when knocking: see `2026-12-14-play-screen-hand-design.md`.

## Screens

1. **Home:** new game (pick the opponent: Bot or a local model), watch a match (pick two models), results, models.
2. **Table:** your hand at the bottom (drag or tap to discard, sorted with meld grouping shown), opponent hand face down, stock and discard pile in the middle, deadwood counter, knock/gin buttons when legal. While the LLM thinks: a visible "thinking" state on its seat, and the UI stays responsive.
3. **Spectator:** both hands face up, a thought bubble per seat with the last `reason`, controls for pause / step / 1× 2× 4×, move counter, seconds per move, illegal-move count.
4. **Hand result:** both hands with melds laid out, lay-offs, points, running score.
5. **Results:** per model pair: games won, average and p95 seconds per move, illegal-move and fallback rate. Replay a game from the log, move by move.
6. **Models:** which GGUF models are on the device, their size, download (with progress and retry) and delete. The screen stays awake while downloading or playing.

Visual design (approved 2026-12-10): `docs/design/mockups/`, with Home, Table, Spectator, Hand result, Results at 390×844. Look "Midnight felt":

- Ground #0E1A16, surfaces #132520 / #12241E, borders #24382F, text #EDEAE0, muted #9FB0A6.
- Amber #E8B04B = the human player and primary actions (dark text #1A1408 on it); teal #7FC8D8 = the AI seat, its thinking state and reasons.
- Cards ivory #F7F4EC, red suits #C8323C, black #1B1F24; card back #1E4B52 with an ivory border.
- Space Grotesk for headings, scores and card faces; Inter for text. Rounded surfaces (14–28 px), 44 px minimum touch targets, stroke icons.
- Hand layout: melds row above, loose (deadwood) cards below with a dashed amber outline. On the Table screen replaced by `2026-12-14-play-screen-hand-design.md`.
- Dark only in v1; light mode later. The Models screen was not mocked; build it in the same look.

## Decision log

One JSON object per AI decision, appended to `decisions.jsonl` (on the phone: app documents folder, exportable through the share sheet; on the PC: a file per run).

```json
{"ts":"…","game_id":"…","hand_no":2,"turn":14,"phase":"discard","seat":1,
 "player_type":"local_llm","model":"qwen2.5-1.5b-instruct-q4_k_m","provider":"llama.cpp",
 "prompt_version":"v1","reasoning":true,"sampling":{"temperature":0.2,"seed":7},
 "view":{…},"legal":["…"],"raw_output":"…","reason":"…","action":"…",
 "valid":true,"retry":false,"fallback":false,"error":null,
 "tokens":{"in":612,"out":41},"latency_ms":{"model":1530,"total":1610},
 "cost_usd":null,"seed":123456}
```

Plus one line per finished game (seed, players, winner, scores), so outcomes can be joined to decisions. Each decision line also stores the **full position** (both hands, stock order, discard pile, seed), not only the player's view, so any position can be relabelled by the Teacher later. Benchmark metrics (legal-move rate, format accuracy, win rate, p95 latency) come from this file. **Training labels never come from the LLMs' own moves**: the log is a source of positions the models actually reach, which the Teacher labels. Changing the prompt means bumping `prompt_version`, never mixing versions silently.

## Training and evaluation

Background: NotebookLM notebook "Training small LLMs to play gin rummy" (private), full texts of the studies cited here.

### Evaluation (v1)

`bin/evaluate.dart` on the PC, same engine and prompts as the app:

- **Fixed position set:** a few thousand positions generated by engine self-play (seeded, versioned, checked in as JSONL), labelled with Greedy's and the Teacher's choice. Held out: never used for training. Per player: legal-move rate, agreement with Teacher, agreement with Greedy, mean value lost vs the Teacher's best move.
- **Round robin:** every player against every other (Random, Greedy, Teacher, each LLM configuration), whole games to 100, enough games per pair for a 95% confidence interval to separate them. Report win rate with CI, points per game, gin and undercut rates, and **number of opponents beaten**, because rankings in card games can be circular (Alpha-Kitten: 15% of top-agent trios beat each other in a circle) and one fixed opponent misleads.
- Every LLM configuration is measured untrained first. That baseline is the first result of the experiment.

### Training (next project, after v1)

> Replaced by `2026-12-13-train-small-model-design.md`. Kept for background. Two corrections: the card-games paper compared model sizes (0.5B–14B) on other games, and its gin results are for 7–9B models only; in the gin study, the agent imitating an LLM won almost no games, the ~8% below belongs to the agent trained without imitation.

The recipe the sources support, closest to "Can LLMs Master Complex Card Games?" (gin rummy was one of its eight games; Qwen2.5 0.5B–14B; 400k gin decisions from a rule-based teacher; action-only JSON output):

1. **Data:** Teacher-labelled positions in **exactly the app's prompt format** (rules primer, raw view, shuffled legal moves), target = Teacher's best action as `{"action": …}`. Order of 400k decisions; positions from engine self-play plus positions the LLMs reached in logged games. Chess (searchless chess) shows small datasets overfit and value-ranked targets beat copying the move: keep the Teacher's values for later steps.
2. **SFT with LoRA** on Qwen3 0.6B / 1.7B, mixing in general instruction data so the model keeps its language skills (the card-games paper mixed general data to stop the decline; exact ratio to be tuned). Export base GGUF + LoRA adapter; llamadart loads adapters.
3. **Preference step** (cheap offline "RL", as SpinGPT did with ORPO): Teacher's best action preferred over worse legal actions.
4. **Online RL** (e.g. GRPO with game results) only if 2–3 level off. The gin study's best reward was knock-first plus a small deadwood-reduction bonus; dense short-term rewards backfired.
5. **Reasons:** v1 trains action-only, as the sources do. Reason text for spectator mode comes later, either templated from the Teacher's analysis or written by Claude for the Teacher's move.

Not to do (from the sources): imitate an imperfect LLM (the gin study's imitation of an LLM guide reached ~8% vs Greedy); train on the yardstick; distil several different teachers into one (Alpha-Kitten: weaker than its best teacher); expect a rules primer alone to make an untrained model play well (Alpha-Kitten: 30B models ignored rules stated word for word).

## Testing (from the owner's "Test best practices" notebook)

- **Engine (most tests):** behaviour tests through the public API (given state + action → expected state/score), including the tricky cases: overlapping melds (a card usable in a set or a run), lay-offs, undercut, big gin, stock-exhaustion draw. Property tests over random seeds: 52 cards always accounted for, deadwood ≥ 0, a player's view never contains the opponent's hidden cards, every game terminates, the bot only plays legal actions.
- **Players / LLM adapter:** parser and retry/fallback logic tested with a fake model that returns scripted outputs (valid, malformed, illegal). Never a real model in the regular test run.
- **Contract check (separate, manual or nightly):** run each real model on a fixed set of positions; check that its output parses and is legal. Catches prompt/model drift.
- **UI / end to end (few):** widget tests with the Bot as opponent. One integration test: start a game → draw → discard → knock → see the hand result. Find elements by semantics labels, no fixed sleeps.
- No clock or randomness inside the engine; timings live in the player layer.

## Spike (first step, throwaway code, findings kept)

A bare Flutter app on the S24 Ultra, before any product code. Measure:

1. Does the Flutter llama.cpp binding build and run? (Else: flutter_gemma.)
2. Three model sizes (~0.5–1B, ~1.5B, ~3–4B, 4-bit): load time, seconds per decision with and without `reason`, JSON parse rate, legal-move rate on a few realistic positions.
3. Two models loaded at once (needed for spectator mode): does memory hold, how much slower?
4. Does grammar-constrained output work through the binding?

The Flutter/Android toolchain setup done for the spike is kept.

### Spike findings (2026-12-10, S24 Ultra, Android 17)

Raw data: `docs/spike/2026-12-10-on-device-llm.jsonl`. 7 hand-made positions, temp 0, Q4_K_M models, llamadart 0.27.1.

- **Binding: llamadart works.** Prebuilt runtimes, no NDK work, models download on the phone from `hf://` URIs into the app cache. Same package runs in `dart run` on the PC.
- **CPU only on the phone.** llamadart refuses Vulkan on the Adreno 750 (known driver bugs). OpenCL loads, but crashed the app on structured (grammar) output and returned visibly different, worse scores than the CPU for the same prompt. Use `ComputeDevice.cpu`.
- **Legal output is solved.** Schema-constrained JSON (`createStructuredJson` with an `enum` of legal moves) and next-token scoring both produced 100% legal moves on every model. The retry/fallback path stays as a safety net but should be rare.
- **Speed per decision (CPU):**

  | Model | score | json_action | json_reason |
  |---|---|---|---|
  | Qwen3 0.6B | 0.3–0.7 s | 0.5–1.0 s | 1.1–2.2 s |
  | Qwen3 1.7B | 0.6–1.5 s | 1.1–1.9 s | 2.5–4.3 s |
  | Gemma 4 E2B | – | – | 2.2–3.7 s (two-model run) |
  | Qwen3 4B | 1.5–3.7 s | 2.5–6.3 s | 4.6–9.4 s |

  Up to ~1.7B fits "quick turns" (two decisions per turn); 4B with reasons is too slow for play but fine for watching.
- **Play quality out of the box is poor at every size.** No model reliably found the knock, the gin, or the obviously loose card; reasons are fluent but often wrong (calling 6♠ 6♦ 6♣ a run). 4B was not clearly better than 1.7B. Bigger is not the fix; better input or fine-tuning is.
- **Position bias.** The good answer was often the last option, and 0.6B's apparent 6/7 in score mode is likely a bias toward late letters. → Shuffle legal-move order per prompt and log the order; evaluate on many engine-generated positions, never on a handful.
- **Two models at once works** (Qwen3 1.7B + Gemma 4 E2B on CPU, 12 GB phone), so spectator mode can keep both loaded.
- **Phone sleep kills the network and stalls play.** Keep the screen awake during matches and model downloads; retry downloads.
- **Next-token scoring** (`engine.scoreNextToken` over lettered moves) is a third answer mode worth keeping: fastest, always legal, gives a probability per move (useful as a confidence display and for training analysis), but no reason text.

Consequences for the design: default device CPU; default answer mode json_action for play, json_reason for spectator, score as an option; default model range 0.6B–1.7B for play; prompt option order shuffled; the evaluation set comes from the engine.

## Decided by the owner

- Flutter; Android first, iPhone later.
- On-device LLM first; Claude designed in, built later.
- LLM vs LLM matches, both watched on the phone (with reasoning) and run at scale for results.
- Smooth play and quick turns matter; polished modern look.
- The spike's toolchain setup is kept.
- Prompts give the model no engine hints (no deadwood or meld annotations): the point is how well LLMs play gin themselves. Instead the prompt opens with a thorough rules primer. A model fine-tuned on this game comes soon after v1.
- In human vs LLM games the opponent's reasoning is hidden during the hand (it would reveal its cards), shown on the hand result screen and in replay; a setting can show it live.

## My calls (correct if wrong)

- Standard gin rummy rules as above (ace low, undercut 25, big gin 31, game to 100).
- Engine picks the meld arrangement; players don't arrange melds by hand. Replaced for the human player by `2026-12-14-play-screen-hand-design.md`.
- One retry then Bot fallback for bad LLM answers.
- `reason` before `action` in the response; reasoning toggleable.
- Two engine bots with separate jobs: Greedy is the yardstick (never trained on), Teacher produces training labels and must first beat Greedy.
- Fine-tuning follows the card-games recipe (action-only JSON, Teacher labels, LoRA, general data mixed in), then a preference step; online RL only if needed.
- Models download in-app from Hugging Face (`hf://` URIs, llamadart's cache); import from a file is a later option.
- Log format JSONL, exported through the share sheet.
- Headless simulator lives in the same repo (`bin/simulate.dart`), talks to llama.cpp on the PC with the same model files and sampling settings as the phone, so results are comparable (sampling settings are logged).
- A game in progress survives closing the app: it is saved as seed + action list and replayed on start.
- LLM vs LLM on the phone runs only while the spectator screen is open; bulk runs belong to the PC.

## Left to the builder

- State management library, package layout below the folders above, animation approach.
- Which llama.cpp Flutter package, within what the spike shows.
- Exact prompt wording (versioned).
- Bot heuristics beyond the outline above.
