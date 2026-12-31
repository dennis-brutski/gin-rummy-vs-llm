# Gin Rummy vs Local AI

A gin rummy game for Android, built with Flutter, where your opponent is a neural network running on
the phone itself. No account, no server.

Three bots are built in and need no download. Level 1 plays by instinct: a small network looks at the
cards once and answers at once. Level 2 plays that network's best moves out against hands you might
hold, and thinks a few seconds. Level 3, the strongest, does the same with a larger network and more
hands, and thinks longest.

You can also play against a language model (LLM), which runs on the phone's CPU through llama.cpp. The
app offers the one trained for it on the Models screen; add others with their Hugging Face link, but
general models play gin rummy badly. Or watch a match between any two players. The app logs every AI
decision, so it is also a test bed for how well small LLMs play cards: win rates, seconds per move,
and how often a model's answer isn't one of the legal moves.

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

## How strong are the bots?

We let them play against 16 other gin rummy bots from GitHub, and they came out ahead of all of them.
These are the results of Level 3:

| Opponent | Level 3 wins | Games |
|---|---|---|
| [Gin Against the House](https://github.com/QuinnLott/gin-against-the-house), the strongest other bot we found | 53.6 ± 2.2% | 2,000 |
| [Florida](https://github.com/mbhaskar1/Gin-Rummy-Research-Challenge), a research bot | 67.8 ± 2.6% | 1,000 |
| [MARJJ](https://github.com/aqibahm/MARJJ), winner of the EAAI 2021 contest | 73.7 ± 2.6% | 1,000 |

Earlier versions played the other 13. All results, how they were measured and what they don't say:
[Matches against other gin rummy bots](docs/matches.md).

## Reasoning: not there yet

No player here reasons in words before it moves. The built-in bots calculate, and the language model
trained for this app only picks a letter from the list of legal moves; neither can say why. The app
can ask a general model for a sentence with its move, but that sentence is often wrong and doesn't
prove why the move was chosen. Models' step-by-step thinking is turned off.

A model that plays well and gives true reasons for its moves is a possible plan for the future. There
is only a [draft](docs/superpowers/specs/2026-12-16-text-moves-and-reasons-design.md) so far.

## Models and data

On Hugging Face, each with how it was trained and how strong it is:

| | What it is |
|---|---|
| [gin-rummy-nets](https://huggingface.co/dennis-brutski/gin-rummy-nets) | The networks of the three built-in bots |
| [A language model](https://huggingface.co/dennis-brutski/models) | A small LLM trained to play gin rummy, for the phone's CPU; weaker than the built-in bots |
| [gin-rummy-mlp](https://huggingface.co/dennis-brutski/gin-rummy-mlp) | The small network the built-in ones started from |
| [gin-rummy-teacher-positions](https://huggingface.co/datasets/dennis-brutski/gin-rummy-teacher-positions) | 500,000 positions with the value of every legal move, to train your own |

To train your own, see [`train/README.md`](train/README.md); the results so far are in
[`docs/training/`](docs/training).

## Install

You need a 64-bit phone with Android 7.0 or newer.

1. On the phone, open the
   [newest release](https://github.com/dennis-brutski/gin-rummy-vs-llm/releases/latest) and download
   the file that ends in `.apk`.
2. Open it. Android asks once whether your browser may install apps: allow it.

To update, install the newer APK over the old one; your games stay.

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
| `engine/` | `gin_engine`, pure Dart: rules, scoring, bots and a simulator for the PC; also `gin-bot`, which [plays other gin bots](engine/bin/house/README.md) |
| `llm/` | `gin_llm`: prompts, reply parsing, the LLM player and the decision log |
| `llm_llamadart/` | Runs the models through llama.cpp; also [plays matches on a PC](llm_llamadart/README.md) |
| `train/` | Python: [trains the networks and the language model](train/README.md) |
| `tool/check.sh` | The repo's checks |
| `docs/` | [The first design](docs/superpowers/specs/2026-12-10-gin-rummy-vs-llm-design.md), later designs, plans, mockups and training results |

The engine decides what is legal. A model only picks from the legal moves; if its answer is
unusable twice in a row, a simple built-in rule plays that move (it knocks as soon as it can) and
the log says so.

## Licence

The code is under the [MIT licence](LICENSE). The fonts in `app/assets/fonts/` are under the SIL
Open Font License (the `-OFL.txt` files next to them). The language models are not part of this repo:
the app downloads them from Hugging Face, and each keeps its own licence, shown on its model page.
