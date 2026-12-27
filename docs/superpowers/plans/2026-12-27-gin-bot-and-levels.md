# gin-bot, levels and a short README: implementation plan

> **For agentic workers:** tasks 2 to 5 become one factory issue each. Tasks 1, 6 and 7 are done by hand: they touch `tool/`, `docs/` and `app/pubspec.yaml`, which the factory may not change, or need the owner's PC. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A developer downloads one archive, plays our strongest bot against another bot with one command, and finds the result in a short README; the app names its bots by level.

**Architecture:** `gin-bot` is a command in `engine/bin/`, next to the native playouts it reuses (`engine/bin/native/playout.rs`, `src/fast_net.dart`, `src/playouts.dart`). The engine's `NetSearchPlayer` gets one new parameter for who plays the deals out, so that the search itself exists only once. Other bots are processes that read and write one JSON object per line.

**Tech Stack:** Dart, Rust (`rustc` for the library, `cargo` only for the connection to Gin Against the House), Flutter for the app.

**Spec:** `docs/superpowers/specs/2026-12-27-gin-bot-and-readme-design.md`

## Order

Task 1 → 2 → 3 → 4 → 6 → 7. Task 5 needs only task 1.

## Global Constraints

- `engine/lib/src/` has no `dart:io`, no `dart:ffi` and no clock. No new package dependencies.
- The app stays pure Dart and plays the same moves as before for the same seed.
- Rules of a match: the EAAI 2021 contest. To 100 points, 25 for gin, 25 for an undercut, no big gin, knock at 10 or less. The engine's own draw rule (20 turns in a row without a draw from the stock) stays.
- Network names: `net512-r1` (was `neural-bot`) and `net1024-r4` (was `big1024-r4`).
- Level 1: `net512-r1`, no search. Level 2: `net512-r1`, 60–960 deals, up to 4 moves. Level 3: `net1024-r4`, 120–1,920 deals, up to 8 moves (`NetSearchPlayer.mega`'s settings).
- Gin Against the House is played at commit `dd74715` of `https://github.com/QuinnLott/gin-against-the-house`. None of its files are copied into this repo.
- No backward compatibility: old saves, logs and names need no reading.
- `bash tool/check.sh` passes at the end of every task. No test needs the network, `cargo` or a real network file, and none has a time limit on speed.

## Review Focus

1. The other bot crashes, answers nonsense or an illegal move, or says nothing: the match stops with the seed, the question and the answer; no move is put in its place and no process stays behind (task 3 tests).
2. The program is stopped in the middle of writing a record line: the same command goes on, and that game is played again (task 3 test).
3. `--record` names the file of another match (other level, opponent or seed): an error, nothing is mixed (task 3 test).
4. All deals end the same way, or there is only one: the interval is not zero wide (task 3 test).
5. The archive is unpacked in a folder with spaces and started from somewhere else: networks, library and `house/` are found (task 3 test for the folder, task 6 by hand).

---

### Task 1 (by hand): Rename the network files

**Files:** `app/assets/net/neural-bot.bin` → `net512-r1.bin`, `app/assets/net/big1024-r4.bin` → `net1024-r4.bin`; `app/pubspec.yaml`, `app/lib/src/models/net_asset.dart`, the comment in `engine/bin/evaluate.dart`.

- [ ] Rename, then `git grep -n "neural-bot\|big1024-r4.bin"` finds nothing outside `docs/`.
- [ ] `bash tool/check.sh` passes; the label `big1024-r4` in the app stays until task 5.

### Task 2: The search with native playouts

**Files:**
- Modify: `engine/lib/src/bots/net_search_player.dart`
- Create: `engine/bin/src/gin_bot/levels.dart`, `engine/bin/src/gin_bot/native_deals.dart`
- Test: `engine/test/net_search_test.dart`, `engine/test/gin_bot_levels_test.dart`

**Interfaces:**
- Consumes: `NativeLibrary`, `FastNet`, `FastNet.at`, `playoutState`, `ViewDealer`, `winStepsAfter`.
- Produces, in `net_search_player.dart` (exported):
  - `typedef DealsPart = ({SeatKnowledge seen, List<Action> legal, List<Action> moves, int from, int count});` (today's private `_Part`)
  - `typedef DealsWork = List<List<int>> Function(DealsPart part);`: per move, `winStepsAfter` for each deal from `from` on
  - `NetSearchPlayer(…, DealsWork? work)`, also on `NetSearchPlayer.mega`; null plays the deals out in Dart as today
  - `int NetSearchPlayer.dealSeed(int seed, PlayerView view)`, static: the seed `ViewDealer` gets today
- Produces, in `native_deals.dart`:
  - `DealsWork nativeDeals({required FastNet playouts, required NetWeights dealing, required WinChances table, required int seed})`: the deals from `ViewDealer`, played out in one call of `playouts.playOut`
- Produces, in `levels.dart`:
  - `enum Level { one, two, three }` with `int number`, `String network` (`net512-r1` or `net1024-r4`), `String search` (`no search`, `60–960 deals`, `120–1,920 deals`)
  - `final class BotFiles`, `BotFiles(String folder)`: loads each network and `libfastnet.so` from `folder` when first needed; a missing file throws a `FileSystemException` with its path. Isolates share a native network by its address.
  - `Player levelPlayer(Level level, BotFiles files, {required int seed})`
  - `final class ContestRules implements Player`, `ContestRules(Player player)`: `player` never sees `BigGin` among the legal moves

- [ ] **Step 1: Failing tests.**
  - `net_search_test.dart`: a `work` that is given is asked for every deal, in parts that follow each other, and its results decide the move.
  - `gin_bot_levels_test.dart`, skipped with a message without `rustc`, library built as in `native_playouts_test.dart`:
    - for 40 positions of `playoutPositions`, a `NetSearchPlayer` with `nativeDeals` gives the same move and the same `winChances` as one without `work` (networks as `_quick()` and `_twoLayers` there; move these helpers to `engine/test/look_ahead/nets.dart`). Positions in which a Dart playout ends with big gin are left out, and the test says how many;
    - `levelPlayer` for a folder without files throws, and the message has the path;
    - with 11 melded cards `ContestRules` plays `Gin`, and its player was not offered `BigGin`.
- [ ] **Step 2:** `bash tool/check.sh test engine/test/gin_bot_levels_test.dart`: fails, `levels.dart` is missing.
- [ ] **Step 3: Implement.** The search loop, the choice of moves and the seeds stay where they are; only the function that `_resultsPerDeal` returns can be replaced.
- [ ] **Step 4:** `bash tool/check.sh` passes; `same_numbers_test.dart` is unchanged.

### Task 3: Match program and message format

**Files:**
- Create: `engine/bin/gin_bot.dart`, `engine/bin/example_bot.py`, and in `engine/bin/src/gin_bot/`: `messages.dart`, `process_player.dart`, `play_command.dart`, `match_command.dart`, `match_record.dart`
- Modify: `engine/lib/src/match.dart`, `engine/lib/src/series.dart`, `engine/lib/src/stats.dart`
- Test: `engine/test/gin_bot_messages_test.dart`, `engine/test/gin_bot_match_test.dart`, `engine/test/stats_test.dart`; helper bot `engine/test/gin_bot/scripted_bot.dart`

**Interfaces:**
- Consumes: task 2; `parseOptions`, `playSeriesGame`, `SeriesGame`.
- Produces:
  - `playGame(…, void Function(GameState over)? onHandOver)` and the same on `playSeriesGame`, called after each hand, also the last
  - `({double lo, double hi}) dealInterval(List<double> shares)` in `stats.dart`: `shares` has side A's share of the two games per deal (0, 0.5 or 1). Mean ± 1.96 standard errors, cut to 0–1; with fewer than 2 deals or no spread, `wilson` with one trial per deal.
  - `Map<String, Object?> moveMessage(PlayerView view, List<Action> legal)`, `Map<String, Object?> handOverMessage(GameState over)`, `({PlayerView view, List<Action> legal}) readMoveMessage(Map<String, Object?> message)` (throws `FormatException`)
  - `ProcessPlayer.start(String command, {String? name, Duration limit = const Duration(seconds: 120)})`, a `Player` with `void handOver(GameState over)` and `Future<void> close()`; runs `command` through `/bin/sh`
  - `Future<int> ginBotCommand(List<String> args, Stream<List<int>> input, StringSink out, StringSink err)`

**Messages**, one JSON object per line:

```json
{"type":"move","handNo":3,"seat":0,"phase":"upcard","hand":["A♦","5♣","…"],"discardPile":["9♦"],"stockCount":31,"scores":[0,29],"takenThisTurn":null,"history":[[1,"pass"]],"legal":["take upcard 9♦","pass"]}
{"move":"pass"}
{"type":"handOver","handNo":3,"kind":"knock","winner":1,"points":12,"undercut":false,"knocker":1,"knockerMelds":[["5♣","6♣","7♣"]],"knockerDeadwood":["2♠"],"defenderMelds":[],"defenderDeadwood":["K♦"],"laidOff":[],"scores":[0,41]}
```

`phase` is the engine's `Phase` name; cards and moves are the engine's texts. After a drawn hand everything about knocker and defender is null or empty.

**Commands**

```
gin-bot match --vs OPPONENT [--level 1|2|3] [--games N] [--seed N] [--jobs N] [--record FILE] [--files FOLDER]
gin-bot play [--level 1|2|3] [--seed N] [--files FOLDER]
```

- OPPONENT is `level1`, `level2`, `level3`, `house`, `house:grandmaster` (both task 4: until then an error that says so) or a command. Defaults: level 3, 100 games, seed 1, one job per core, `FOLDER` the program's own folder.
- `--games` must be even: deal `d` has seed `seed + d` and is played with side A in seat 0, then in seat 1. Neither the seed nor hidden cards go to the other bot.
- A line per finished game on stderr: number, who won, score so far, time so far, estimated end. The summary on stdout:

```
level3 (net1024-r4, 120–1,920 deals) vs level1 (net512-r1, no search)
100 games: 50 deals, each played twice with seats swapped
level3 won 64 of 100: 64.0% [54.3–73.7]
time per move: level3 812 ms, level1 1 ms
```

- Time per move counts decisions with more than one legal move.
- `--record`: the first line says level, opponent, networks and seed, then one line per game. A file with another first line is an error (exit code 64); a last line that is cut off is dropped. `--games` may be larger than before.
- `play` answers each `move` message, reads over `handOver`, and answers a line it can't read with `{"error":"…"}` and goes on.
- An error of the other bot ends the match with exit code 1 and prints the game's seed, the question and the answer (or `no answer within 120 s`). All processes are ended.

- [ ] **Step 1: Failing tests.**
  - Messages: a position goes there and back unchanged in every phase; the message of a position has none of the opponent's cards except those in `history`; the hands of a finished hand are in `handOver`.
  - `dealInterval([1, .5, .5, 0])` is 0.5 ± 0.400 (to 3 places); `[1]` and `[1, 1, 1]` give a `lo` below 1.
  - With `scripted_bot.dart` (run with the test's own Dart; modes `first`, `illegal`, `garbage`, `silent`, `exit`): a whole match against `first`; each of the others stops the match as above, `silent` with a short limit given in the test.
  - Record: stop after 4 of 8 games, cut the last line, start again: the summary is that of an uninterrupted match; another seed: exit code 64.
  - `play`, fed the messages of a game, gives a legal move for each; a broken line gives `error` and the next one an answer.
  - `--games 3` and an unknown option: usage, exit code 64. A `--files` folder with a space in its name works.
  - `example_bot.py` plays a game to its end (skipped without `python3`).
- [ ] **Step 2:** the new tests fail.
- [ ] **Step 3: Implement.** `example_bot.py` is under 40 lines, uses only the standard library, takes a random legal move and goes gin or knocks when it can.
- [ ] **Step 4:** `bash tool/check.sh` passes.

### Task 4: The connection to Gin Against the House

**Files:**
- Create: `engine/bin/house/build.sh`, `engine/bin/house/bridge.rs`, `engine/bin/house/README.md`, `engine/bin/src/gin_bot/house_player.dart`
- Modify: `engine/bin/src/gin_bot/match_command.dart`
- Test: `engine/test/gin_bot_house_test.dart`

**Interfaces:**
- Consumes: `ProcessPlayer`'s way of starting and ending a process; `onHandOver`.
- Produces: `HousePlayer.start(String folder, {required bool grandmaster, required int seed})`, a `Player` with `handOver` and `close`.

The spike has a working version to start from: `engine/bin/native/bridge.rs` and `class House` in `engine/bin/gath_vs.dart` on the branch `origin/spike/learn-from-search`.

- `build.sh`: fetches his repo at commit `dd74715` into `source/` next to the script, copies `bridge.rs` to `source/src/bin/`, runs `cargo build --release --bin bridge` there and leaves the program where `HousePlayer` looks for it. Cargo finds files in `src/bin/` by itself, so his `Cargo.toml` stays as it is. Without `git` or `cargo` it says what is missing. A second run is quick. `source/` is git-ignored by a `.gitignore` in the folder.
- `bridge.rs` reads his network files relative to the folder given as its first argument, not from a path fixed when it was built.
- His card numbers: spades, hearts, diamonds, clubs, each ace to king, from 0. His request has a `profile` of the opponent, counted over the hands of the game.
- `--vs house` before `build.sh` was run: exit code 1 and the command to run.
- The summary names him `house (tournament, dd74715)` or `house (grandmaster, dd74715)`.

- [ ] **Step 1: Failing tests** with a pretended bridge (a small Dart program): card numbers there and back for all 52 cards; the request for a position in each phase, field by field; `profile` after a knock and after a gin of the opponent and after a drawn hand; a whole game; the message when the program is missing.
- [ ] **Step 2:** they fail.
- [ ] **Step 3: Implement.** `README.md` in `house/`: what it is, whose code it fetches, its licence (MIT), the command.
- [ ] **Step 4:** `bash tool/check.sh` passes. The real bot is tried in task 6: the sandbox can't fetch it.

### Task 5: Levels in the app

**Files:**
- Modify: `app/lib/src/models/bot_catalog.dart`, `net_asset.dart`, `move_chances.dart`, `participant.dart`, `opponent_roster.dart`, `app/lib/src/settings.dart`, `app/lib/src/game/game_starter.dart`, `table_insights.dart`, `app/lib/src/ui/home_screen.dart`, `opponent_sections.dart`, `table_screen.dart`, and other places that name the bots; `llm/lib/src/decision_log.dart`, `decision_log_reader.dart`
- Create: `app/lib/src/ui/bots_screen.dart`
- Test: `app/test/bots_screen_test.dart`, `app/test/opponent_sections_test.dart`, `app/test/decision_log_test.dart`

**Texts**

| Id | Label | Description | Detail |
|---|---|---|---|
| `level1` | Level 1 bot | Plays by instinct: its network looks at the cards once and picks a move. | `net512-r1 · no search · instant` |
| `level2` | Level 2 bot | Tries its 4 best moves against hands you might hold. | `net512-r1 · Monte Carlo, 60–960 deals · a few seconds` |
| `level3` | Level 3 bot | Tries its 8 best moves, with a larger network and more hands. | `net1024-r4 · Monte Carlo, 120–1,920 deals · slowest` |

Settings: the switch is called `Show a bot's moves`; its two rows are `Level 3 bot` with `Thinks longer` and `Level 2 bot` with `Answers faster`. Nothing says `Strongest` until task 7. The line over the hand reads `How often the Level 1 bot plays each move`, and the screen reader says `Level 1 bot 62%, Level 1 bot's move`.

**Page `How the bots think`** (`BotsScreen`, built like `RulesScreen`), opened by a `?` button in the Bots header wherever an opponent is picked:

- **Network.** It looks at everything the bot can see and rates each move. It learned by playing against itself, and later from its own searches. net1024 means that its two layers have 1,024 units each. Wider can hold more, but takes longer to calculate. r4 means the fourth round of training.
- **Monte Carlo search.** The bot can't see your cards, so it imagines many hands you might hold. It plays each of its best moves out against them to the end of the hand, and takes the move that wins the game most often.
- **Deals.** How many hands it imagines: fewer when one move is clearly best, more when it's close.
- **Networks in this version.** Level 1 and 2: net512-r1. Level 3: net1024-r4.

**Interfaces:**
- `BotInfo` gets `String network`. Constants `level1Bot`, `level2Bot`, `level3Bot`; `NetAsset.net512` and `NetAsset.net1024`; `Settings.level3Moves`, saved as `level3_moves`.
- `DecisionLog.onGameEnd(GameRecord r, List<String> playerTypes, {List<String?> networks = const []})` writes `networks` by seat, null for a human or a model; `LoggedGame.networks` reads it.

- [ ] **Step 1: Failing tests:** the three cards with their texts; the `?` button opens the page with its four headings, is at least 44 × 44, has the label `How the bots think` and does not open or close the section; the page fits a small phone with large text without overflow; a finished game against Level 3 logs `networks` with `net1024-r4` and null.
- [ ] **Step 2:** they fail.
- [ ] **Step 3: Implement.** Rename identifiers with the texts; `git grep -niE "neural bot|mega" app llm` finds nothing afterwards except in `NetSearchPlayer.mega`'s name.
- [ ] **Step 4:** `bash tool/check.sh` passes; the screenshots are made anew (`SCREENSHOTS=1 bash tool/check.sh test app/test/screenshots_test.dart`).

**Tests that change:** the tests in `app/test/` that name the bots by label, id or constant (among them `home_test`, `opponent_roster_test`, `participant_test`, `spectator_test`, `table_screen_test`, `app_session_test`, `game_starter_test`, `results_screen_test`, `move_chances_test`, `net_asset_test`): only the names.

### Task 6 (by hand, the owner's PC): Archive and matches

**Files:** `tool/build-gin-bot.sh`, `docs/results.md`

- [ ] `tool/build-gin-bot.sh` makes `gin-bot-linux-x64.tar.gz`: the compiled program, `libfastnet.so` (`rustc … -C target-cpu=x86-64-v3`, which needs a processor from about 2013 on; the program says so if it is older), the three networks, `house/`, `example_bot.py`, `LICENSE`.
- [ ] Unpack it in an empty folder with a space in its name and run every command from another folder.
- [ ] Compare native and Dart moves of Level 3 with the real networks on 50 positions. Report how many differ and why; the owner decides before anything is published.
- [ ] 20 games against the House with a stopwatch: how long will the matches take, and what share of the time is dealing? Dealing runs in Dart (about 0.6 ms per deal measured); if it is more than a quarter, let the native network do its arithmetic first.
- [ ] Write down the three seeds, then play: House `tournament` 2,000 (seed 33,000,000), House `grandmaster` 1,000 (seed 33,100,000), Level 2 1,000 (seed 33,200,000). No change to the number of games after the start.
- [ ] `docs/results.md` with all three, whatever came out, plus MARJJ (737 of 1,000, played with the spike's program).

### Task 7 (by hand): README, docs, release

- [ ] The README and `docs/connect-your-bot.md`, `docs/how-it-works.md`, `docs/development.md` as in the spec. Go through the old README line by line: everything is somewhere.
- [ ] `Strongest` on Level 3, in the cards and the settings, only if its interval against Level 2 is above 50%.
- [ ] The owner: a signing key for the APK, the GitHub release with archive and APK, a look at the history, the repo to public, a message to the author of Gin Against the House.
