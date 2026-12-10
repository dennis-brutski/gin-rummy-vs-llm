# Flutter App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The Android app in `app/`: play a game to 100 against the Bot or an on-device LLM, watch two LLMs play, see results and replays, and manage models, in the approved "Midnight felt" look.

**Architecture:** Flutter package `app/` (`gin_app`) on top of `gin_engine`, `gin_llm` and `gin_llm_llamadart` (path dependencies). One `GameController` (a `ChangeNotifier`) drives any game: each seat is a `Player`; the human seat is a `HumanPlayer` whose `decide` completes when the UI taps. Screens only read the controller and call it. Everything that touches files, models or the device (saved games, decision log, model downloads, wakelock, share sheet) sits behind small interfaces with in-memory fakes, so widget tests run with the Bot and no model.

**Tech Stack:** Flutter 3.50 / Dart 3.14; `flutter_test`; new dependencies (allowed by this plan): `path_provider`, `share_plus`, `wakelock_plus`. State: `ChangeNotifier` + `ListenableBuilder`, no state library. Navigation: `Navigator` with `MaterialPageRoute`.

**Spec:** `docs/superpowers/specs/2026-12-10-gin-rummy-vs-llm-design.md` (Screens, Visual design, Players, Decided by the owner, My calls). **Mockups:** `docs/design/mockups/*.html` (approved; 390×844; read them for layout, copy and sizes).

Plan 3 of 4. Uses plan 1 (`docs/superpowers/plans/2026-12-10-engine-core.md`) and plan 2 (`docs/superpowers/plans/2026-12-11-llm-player.md`): `Card`, `Action` and ids, `GameState`, `newGame`, `legalActions`, `apply`, `nextHand`, `bestMelds`, `scoreHand`/`HandResult`, `PlayerView`, `viewFor`, `Player`, `Decision`, `GreedyPlayer`, `LlmPlayer`, `AnswerMode`, `DecisionLog`, `LlamadartClient`.

## Global Constraints

- Package skeletons already exist (`pubspec.yaml` with every dependency this plan needs, `pubspec.lock`, `analysis_options.yaml`, an empty library file). Agents have no network, so they never add or change dependencies; if one seems needed, stop and say so.
- Colours exactly (spec, Visual design): ground `#0E1A16`; surfaces `#132520`, `#12241E`; border `#24382F`; text `#EDEAE0`; muted `#9FB0A6`; amber `#E8B04B` (you, primary actions; text on it `#1A1408`); teal `#7FC8D8` (the AI seat, thinking, reasons); card face `#F7F4EC`; red suits `#C8323C`; black suits `#1B1F24`; card back `#1E4B52` with a `#F7F4EC` border.
- Fonts: bundled `app/assets/fonts/SpaceGrotesk.ttf` (family `Space Grotesk`: headings, scores, card faces) and `Inter.ttf` (family `Inter`: text). No runtime font download.
- Dark only. Corner radii 14–28; every tappable thing at least 44×44 logical px; stroke icons (Material `Icons.*_outlined` / `_rounded` are fine).
- Every interactive widget and every card has a `Semantics` label; tests find widgets by those labels or by text, never by fixed sleeps (`pump`/`pumpAndSettle` and fake async only).
- Card labels are the engine's card text (`Q♠`, `10♦`); action buttons call the engine's `Action`s, never build ids by hand.
- The UI never blocks while a player decides: `decide` futures run while frames keep rendering; the AI seat shows a thinking state with elapsed seconds.
- In human vs LLM games the LLM's `reason` is hidden during the hand, shown on the hand result and in replay; setting `showReasoningLive` (default off) shows it on the table.
- A game in progress is saved after every action as `{seed, players, actions: [ids…]}` and restored on start by replaying through the engine.
- The screen stays awake (`wakelock_plus`) while a game or match screen is open or a model downloads.
- LLMs run on the CPU only (spike). The decision log file is `decisions.jsonl` in the app documents folder; Results reads it, Export shares it.
- `app/lib/` imports `llamadart` only in `lib/src/device/` (the real adapters); everything else uses the interfaces.

## Review Focus

1. The human taps a card or button while the AI is thinking, or taps twice fast: nothing happens and nothing breaks; only legal actions for the seat to move are enabled. → Task 3 test `taps while the AI thinks do nothing`.
2. The app is closed mid-hand and reopened: the same hand, same cards, same turn. A saved game that no longer replays (engine changed) is dropped with a message, never a crash. → Task 2 tests `restore replays to the same state`, `unreplayable save is dropped`.
3. A model that is not downloaded is picked: the user is sent to Models instead of starting a game that fails. → Task 5 test `picking a missing model opens Models`.
4. A download fails halfway (phone sleeps, network drops): the row shows the error and a Retry button; a half file never counts as installed. → Task 5 test `failed download offers retry`.
5. Small screens (360×640) and large text (textScaleFactor 1.3): the table still shows 11 cards without overflow errors. → Task 3 test `fits 360x640 at text scale 1.3`.

---

### Task 1: App package, theme and the card widget

**Files:**
- Exists: `app/` (made with `flutter create --org dev.ginrummy --project-name gin_app --platforms android`; pubspec with all dependencies and both fonts).
- Create: `app/lib/src/ui/theme.dart`, `app/lib/src/ui/playing_card.dart`
- Modify: `app/lib/main.dart`
- Test: `app/test/playing_card_test.dart`, `app/test/theme_test.dart`

**Interfaces:**
- Consumes: `Card`, `Suit` (plan 1).
- Produces:
  - `abstract final class AppColors` with the Global Constraints colours as `static const Color` fields: `ground, surface, surfaceAlt, border, text, muted, amber, onAmber, teal, cardFace, suitRed, suitBlack, cardBack`.
  - `ThemeData buildTheme()`: dark, `scaffoldBackgroundColor: AppColors.ground`, text theme in Inter with headline/title styles in Space Grotesk, amber `FilledButton`, minimum button size 44.
  - `class PlayingCard extends StatelessWidget` – `PlayingCard({required Card? card, bool faceUp = true, bool selected = false, bool loose = false, double width = 52, VoidCallback? onTap})`; `card` null or `faceUp: false` draws the back. Size ratio 52×74. Semantics label: card text face up, `Face-down card` otherwise; `selected` lifts it 10 px with an amber outline; `loose` gives a dashed amber outline (deadwood).
  - `main.dart`: `runApp(GinApp())` showing a placeholder Home title `Gin vs LLM` (Task 5 replaces it).

- [ ] **Step 1: Run** `bash tool/check.sh` – expected: the generated counter test passes; delete `app/test/widget_test.dart` in Step 2.
- [ ] **Step 2: Write the failing tests:** `face-up card shows rank and suit in the suit colour` (`Q♠` text present, colour `suitBlack`; `10♦` in `suitRed`); `face-down card has the back colour and its label`; `tap calls onTap`; `selected card is lifted`; `theme uses the ground colour and Space Grotesk headlines`.
- [ ] **Step 3: Run** `cd app && flutter test` – expected: FAIL.
- [ ] **Step 4: Implement** `theme.dart`, `playing_card.dart`, `main.dart`.
- [ ] **Step 5: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 6: Commit** `git commit -m "app: package, theme, playing card"`.

### Task 2: GameController, HumanPlayer and saved games

**Files:**
- Create: `app/lib/src/game/human_player.dart`, `app/lib/src/game/game_controller.dart`, `app/lib/src/game/game_store.dart`
- Test: `app/test/game_controller_test.dart`

**Interfaces:**
- Consumes: `newGame`, `legalActions`, `apply`, `nextHand`, `viewFor`, `Player`, `Decision`, `GameState`, `Phase`, `HandResult`, `GreedyPlayer`, `RandomPlayer`.
- Produces:
  - `class HumanPlayer implements Player` – `name` `You`; `decide` returns a future the controller completes through `GameController.act`.
  - `class SeatInfo` – `name`, `kind` (`'human' | 'bot' | 'llm'`), `Player player`.
  - `class GameController extends ChangeNotifier` – `GameController({required List<SeatInfo> seats, required int seed, required GameStore store, List<String> replay = const [], void Function(GameState before, int seat, List<Action> legal, Decision d)? onDecision})`.
    Getters: `GameState state`, `int? thinkingSeat`, `Duration thinkingFor` (updated every 100 ms while thinking), `List<Action> humanLegal` (empty unless the human seat is to move and not busy), `Map<int, Decision> lastDecision`, `List<Decision> handDecisions` (this hand, in order), `HandResult? lastHandResult`, `bool paused`, `double speed` (1, 2, 4).
    Methods: `Future<void> start()` (runs the loop until hand over / game over or a human decision is needed), `void act(Action a)` (ignored unless `a` is in `humanLegal`), `Future<void> nextHand()`, `void pause()`, `void resume()`, `Future<void> step()` (one decision while paused), `void setSpeed(double)`, `void dispose()`.
    Between two non-human decisions it waits `Duration(milliseconds: (600 / speed).round())` so moves are watchable; none before a human move.
  - `abstract interface class GameStore { Future<SavedGame?> load(); Future<void> save(SavedGame g); Future<void> clear(); Future<List<SavedGame>> finished(); Future<void> addFinished(SavedGame g); }`, `class SavedGame { int seed; List<String> players /* 'human' | 'bot' | model id */; List<String> actions; Map<String, Object?> toJson(); factory SavedGame.fromJson(Map) }`, `class MemoryGameStore implements GameStore` (tests), `class FileGameStore implements GameStore` (`current_game.json`, `finished_games.jsonl` in a given directory).
  - `GameState? replayActions(int seed, List<String> ids)`: applies ids by matching `legalActions(...).id`; returns null if an id is not legal at its step (the engine changed).

- [ ] **Step 1: Write the failing tests:**
  - `bot vs bot plays a hand to the end` (two `GreedyPlayer` seats, `start()` completes with phase handOver or gameOver).
  - `human seat waits for act` (human vs Greedy: after `start()` and `pump`, `humanLegal` is non-empty; `act(humanLegal.first)` advances).
  - `act ignores illegal or foreign actions`.
  - `thinkingSeat is set while the bot decides` (a `Player` whose `decide` awaits a `Completer`).
  - `pause stops after the current decision; step does exactly one`.
  - `restore replays to the same state`: play 15 actions, save, rebuild from `store.load()` – `state` equal in hands, discard, stock, turn.
  - `unreplayable save is dropped`: a save with a bogus id → `replayActions` null and the controller starts a fresh game and `store.clear()` was called.
  - `finished game is stored`.
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement** the three files.
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 5: Commit** `git commit -m "app: game controller, human player, saved games"`.

### Task 3: Table screen

**Files:**
- Create: `app/lib/src/ui/table_screen.dart`, `app/lib/src/ui/hand_view.dart`, `app/lib/src/ui/seat_header.dart`
- Test: `app/test/table_screen_test.dart`

**Interfaces:**
- Consumes: `GameController`, `PlayingCard`, `AppColors`, `bestMelds`, `MeldResult`.
- Produces: `TableScreen({required GameController controller, bool showReasoningLive = false, required VoidCallback onHandOver})`; `HandView({required List<Card> cards, Card? selected, ValueChanged<Card>? onTap})` – melds row (from `bestMelds`) above, loose cards below with `loose: true`, deadwood total label `Deadwood N`; `SeatHeader({name, score, isAi, Duration? thinking, String? reason})`.
Layout as `docs/design/mockups/table.html`: top bar (menu, `Game to 100`, scores), opponent seat with face-down cards and thinking chip `Thinking 1.2s` (teal), centre stock (label `Stock, N cards`) and discard pile (label `Discard pile, top <card>`), your hand, action bar. Interaction: in the draw phase tap the stock or the discard pile; in the upcard phase buttons `Take <card>` and `Pass`; in the discard phase tap a card to select, then the amber button `Discard <card>`; `Knock with <card>` / `Gin with <card>` / `Big gin` appear only when the matching action is legal for the selected card (big gin without selection). `onHandOver` fires when the phase becomes handOver or gameOver.

- [ ] **Step 1: Write the failing tests** (controller with a scripted bot; `tester.view.physicalSize` 390×844 unless stated):
  - `draw from stock, select, discard` (labels `Stock, …` then a card label, then `Discard <card>`).
  - `upcard offers take and pass`.
  - `knock button appears only when legal` (use a seed/debug state where knocking is legal).
  - `taps while the AI thinks do nothing` (thinking chip visible; tapping stock and cards changes no state).
  - `reason hidden unless showReasoningLive`.
  - `fits 360x640 at text scale 1.3` (11 cards, no overflow exception: `tester.takeException()` is null).
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement** the three widgets.
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 5: Commit** `git commit -m "app: table screen"`.

### Task 4: Hand result and game over, end-to-end test

**Files:**
- Create: `app/lib/src/ui/hand_result_screen.dart`
- Test: `app/test/hand_result_test.dart`, `app/test/play_flow_test.dart`

**Interfaces:**
- Consumes: `GameController.lastHandResult`, `handDecisions`, `state.scores`, `HandView`.
- Produces: `HandResultScreen({required GameController controller, required VoidCallback onNext, required VoidCallback onHome})`. Layout as `docs/design/mockups/hand-result.html`: headline by kind (`Gin! +N`, `Big gin! +N`, `Knock +N`, `Undercut! +N`, `Draw`, with who scored), both hands with melds and the defender's lay-offs marked, running score, section `How <model> played the hand` listing each AI decision of the hand with its action and reason (hidden when the AI seat is the Bot: Bot decisions have no reason), buttons `Next hand` (amber) or, at game over, `Game over: <winner> wins <a>–<b>` with `Home`.

- [ ] **Step 1: Write the failing tests:** `knock result shows points and both hands`; `undercut headline`; `AI reasons listed after the hand`; `game over shows winner and Home`. End-to-end `play_flow_test.dart`: the full `GinApp` with an injected Bot opponent and a fixed seed: Home → New game → Bot → draw → discard → … until a knock is legal → `Knock with …` → hand result visible → `Next hand` → table again. (Pick the seed by running the engine headless in the test setup until a hand where the human can knock within 10 turns by always drawing stock and discarding Greedy's choice; the test drives the human by asking `GreedyPlayer` which card to tap.)
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement** the screen and the route from `TableScreen.onHandOver`.
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 5: Commit** `git commit -m "app: hand result, game over, play flow test"`.

### Task 5: Home, settings, Models screen and the on-device LLM

**Files:**
- Create: `app/lib/src/ui/home_screen.dart`, `app/lib/src/ui/models_screen.dart`, `app/lib/src/models/model_catalog.dart`, `app/lib/src/models/model_store.dart`, `app/lib/src/settings.dart`, `app/lib/src/device/llamadart_models.dart`, `app/lib/src/device/device_services.dart`
- Modify: `app/lib/main.dart`
- Test: `app/test/home_test.dart`, `app/test/models_screen_test.dart`

**Interfaces:**
- Consumes: `LlmPlayer`, `AnswerMode`, `LlamadartClient.load`, `DecisionLog`, `GreedyPlayer`, `GameController`, `GameStore`.
- Produces:
  - `class ModelInfo { String id; String label; String uri; int approxMb; }` and `const List<ModelInfo> modelCatalog` = Qwen3 0.6B (`hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf`, ~400), Qwen3 1.7B (`hf://unsloth/Qwen3-1.7B-GGUF/Qwen3-1.7B-Q4_K_M.gguf`, ~1100), Qwen3 4B (`hf://unsloth/Qwen3-4B-GGUF/Qwen3-4B-Q4_K_M.gguf`, ~2500), Gemma 4 E2B (the spike's URI, see `docs/spike/2026-12-10-on-device-llm.jsonl`).
  - `abstract interface class ModelStore { Future<Set<String>> installed(); Stream<double> download(ModelInfo m); Future<void> delete(ModelInfo m); Future<LlmClient> open(ModelInfo m); }` with `FakeModelStore` in `app/test/support/` and the real `LlamadartModelStore` in `device/` (download = llamadart's `hf://` cache; installed only after a completed download; `open` loads on CPU).
  - `class Settings extends ChangeNotifier { bool showReasoningLive; AnswerMode mode /* default jsonReason */; }` persisted as `settings.json` in the documents folder (behind `DeviceServices`).
  - `abstract interface class DeviceServices { Future<Directory> documents(); Future<void> keepAwake(bool on); Future<void> share(File f); }` with a fake in `app/test/support/`.
  - `GinApp({required ModelStore models, required GameStore games, required DeviceServices device, Settings? settings})`; `main.dart` wires the real ones.
  - Home as `docs/design/mockups/home.html`: `Continue game` (only with a saved game), `New game` → opponent picker (`Bot`, then each catalog model with an `Installed` / `Not downloaded` badge), `Watch a match` (Task 6), `Results` (Task 7), `Models`, settings sheet (show reasoning live; answer mode with reason / action only).
  - Models screen (not mocked; same look): one row per catalog model with size, state (`Installed`, `Downloading 42%`, `Failed: <message>`, `Not downloaded`) and buttons `Download` / `Retry` / `Delete` (confirm dialog).
  - An LLM opponent is `LlmPlayer(client: await models.open(m), mode: settings.mode, gameSeed: seed)`; its decisions go to `DecisionLog` writing `decisions.jsonl` (via the controller's `onDecision`).

- [ ] **Step 1: Write the failing tests:** `continue only with a saved game`; `new game against the Bot opens the table`; `picking a missing model opens Models`; `download shows progress then Installed`; `failed download offers retry`; `delete asks first`; `settings persist`.
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement**; keep `llamadart` imports in `lib/src/device/`.
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass. If `flutter test` now fails because llamadart's native-assets build hook needs the network, stop and report it (the factory's checks have none): it is a setup question for the owner, not something to work around in code.
- [ ] **Step 5: Commit** `git commit -m "app: home, settings, models, on-device LLM opponent"`.
- [ ] **Step 6 (owner, by hand):** `flutter run -d <S24>`, download Qwen3 0.6B, play a hand against it.

### Task 6: Spectator screen

**Files:**
- Create: `app/lib/src/ui/spectator_screen.dart`, `app/lib/src/ui/match_setup.dart`
- Test: `app/test/spectator_test.dart`

**Interfaces:**
- Consumes: `GameController` (pause/resume/step/speed, `lastDecision`, `thinkingFor`), `HandView`, `SeatHeader`, `ModelStore`, `DecisionLog`.
- Produces: `MatchSetup` (pick two installed models, or a model and the Bot; `Start`), `SpectatorScreen({required GameController controller})` as `docs/design/mockups/spectator.html`: both hands face up, a teal reason bubble per seat with its last reason and action, controls `Pause`/`Play`, `Step`, `1×` `2×` `4×`, footer `Move N · X.Xs/move · illegal M / K fallback` from the decisions' meta (`valid`, `fallback`, `latency_ms`). Keeps the screen awake; leaving it pauses the game (spec: LLM vs LLM on the phone runs only while watched). Hand result uses `HandResultScreen` with auto-continue after 3 s unless paused.

- [ ] **Step 1: Write the failing tests** (two scripted fake-LLM players through `FakeModelStore`): `both hands are face up`; `bubbles show each seat's last reason`; `pause and step`; `speed buttons change the delay`; `counters count illegal and fallback decisions`; `leaving the screen pauses`.
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 5: Commit** `git commit -m "app: spectator screen"`.

### Task 7: Results, replay and export

**Files:**
- Create: `app/lib/src/results/results_model.dart`, `app/lib/src/ui/results_screen.dart`, `app/lib/src/ui/replay_screen.dart`
- Test: `app/test/results_model_test.dart`, `app/test/results_screen_test.dart`

**Interfaces:**
- Consumes: decision and game lines of `decisions.jsonl` (plan 2 Task 4 field names), `GameStore.finished()`, `wilson` (plan 1), `replayActions`, `DeviceServices.share`.
- Produces:
  - `class PairResult { String a; String b; int games; int winsA; int winsB; (double, double) ciA; double meanSecA, p95SecA, meanSecB, p95SecB; double illegalRateA, fallbackRateA, illegalRateB, fallbackRateB; }` and `List<PairResult> summarize(Iterable<Map<String, Object?>> lines)`; "illegal" = decision lines with `valid: false`; seconds from `latency_ms.total`.
  - `ResultsScreen` as `docs/design/mockups/results.html`: tabs `vs you` and `Round robin`, one card per pair with win bar and 95% interval, s/move, legal-move rate; list of finished games → `ReplayScreen`; `Export log` shares `decisions.jsonl`.
  - `ReplayScreen({required SavedGame game, required List<Map<String, Object?>> decisions})`: both hands face up, step back/forward through the actions, the AI's reason for each of its moves.

- [ ] **Step 1: Write the failing tests:** `summarize counts games, wins and rates` (hand-written JSONL lines with known numbers: 3 games, 2 wins, one `valid: false`, latencies 1000/2000/3000 ms → mean 2.0 s, p95 3.0 s); `empty log shows the empty state`; `replay steps forward and back`; `export shares the log file`.
- [ ] **Step 2: Run** – expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `bash tool/check.sh` – expected: pass.
- [ ] **Step 5: Commit** `git commit -m "app: results, replay, export"`.
