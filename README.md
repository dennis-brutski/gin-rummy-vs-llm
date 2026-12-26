# Gin Rummy vs Local AI

A gin rummy game for Android, built with Flutter, where your opponent is a neural network running on
the phone itself. No account, no server.

Two opponents are built in and need no download. The Neural bot is a small network that got better
by playing against itself, and answers at once. The Thinking Neural bot plays the
Neural bot's best moves out against hands you might hold, and thinks a few seconds. big1024-r4, the
strongest, does the same with a larger network and thinks longest. Its name says what it is: a network
with layers 1,024 wide, from the fourth round of training.

You can also play against a language model (LLM): add one with its Hugging Face link, and it runs on
the phone's CPU through llama.cpp. General models play gin rummy badly; models trained for it will
be published later. Or watch a match between any two players, and read the reason a model gives for
each move. The app logs every AI decision, so it is also a test bed for how well small LLMs play
cards: win rates, seconds per move, and how often a model's answer isn't one of the legal moves.

| Home | Settings | Models |
|---|---|---|
| <img src="screenshots/home.png" width="240" alt="Home"> | <img src="screenshots/settings.png" width="240" alt="Settings"> | <img src="screenshots/models.png" width="240" alt="Models"> |
| **Play** | **Hand result** | **Game over** |
| <img src="screenshots/play.png" width="240" alt="Play"> | <img src="screenshots/hand-result.png" width="240" alt="Hand result"> | <img src="screenshots/game-over.png" width="240" alt="Game over"> |
| **Watch a match** | **Results** | **Replay** |
| <img src="screenshots/spectator.png" width="240" alt="Watch a match"> | <img src="screenshots/results.png" width="240" alt="Results"> | <img src="screenshots/replay.png" width="240" alt="Replay"> |
| **Replay: choose a hand** | | |
| <img src="screenshots/replay-hands.png" width="240" alt="Replay: choose a hand"> | | |

**Play, with the phone held sideways**

<img src="screenshots/play-landscape.png" width="600" alt="Play in landscape">

The screenshots are rendered by a test, with made-up games and results. After a UI change,
regenerate them with:

```sh
SCREENSHOTS=1 bash tool/check.sh test app/test/screenshots_test.dart
```

## Build and run

You need Flutter with Dart 3.14.2 or later, the Android SDK and an Android phone.

```sh
bash tool/check.sh get            # fetch packages and native runtimes
cd app && flutter run --release   # build, install and start on the connected phone
```

Run the checks (analysis and tests of every package) from the repo root:

```sh
bash tool/check.sh
```

To copy the games played on the phone to the PC, connect it over USB or wireless debugging and run
`bash tool/pull-phone-games.sh`. It needs `adb` and puts the decision log and the finished games in
`train/phone/`, which git ignores. Uninstalling the app deletes the games on the phone, so this copy
is also the backup. Each pull replaces the files there, and a reinstalled app starts with empty ones:
after reinstalling, move the old copy out of `train/phone/` before you pull again.

## Structure

| Folder | What it is |
|---|---|
| `app/` | The Flutter app: screens, game controller, model downloads, results |
| `engine/` | `gin_engine`, pure Dart: rules, scoring, bots and a simulator for the PC |
| `llm/` | `gin_llm`: prompts, reply parsing, the LLM player and the decision log |
| `llm_llamadart/` | Runs the models through llama.cpp; also [plays matches on a PC](llm_llamadart/README.md) |
| `tool/check.sh` | The repo's checks |
| `docs/` | [Design](docs/superpowers/specs/2026-12-10-gin-rummy-vs-llm-design.md), plans and mockups |

The engine decides what is legal. A model only picks from the legal moves; if its answer is
unusable twice in a row, a simple built-in rule plays that move (it knocks as soon as it can) and
the log says so.

## Licence

The code is under the [MIT licence](LICENSE). The fonts in `app/assets/fonts/` are under the SIL
Open Font License (the `-OFL.txt` files next to them). The models are not part of this repo: the
app downloads them from Hugging Face, and each keeps its own licence, shown on its model page.
