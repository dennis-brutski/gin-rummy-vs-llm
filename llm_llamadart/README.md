# gin_llm_llamadart

The llamadart adapter for `gin_llm` (`LlamadartClient`) and a PC command that
plays a local GGUF model against a bot, one that measures its value lost on
labelled positions, and one that writes its letter probabilities for the
training check.

The model runs on the CPU (`ComputeDevice.cpu`) with a 4096-token context and
thinking turned off. Every command takes `--device gpu` to run it on a GPU
backend (Vulkan on the PC) instead; GPU arithmetic can differ slightly from the
CPU's, so a rare move may differ from the phone's: use it for speed (game
tests, value lost), not for exact replays. Without a usable GPU the command
stops with a message naming `--device gpu`; it never falls back to the CPU. The commands
themselves are in `gin_llm` (`package:gin_llm/commands.dart`) and tested there
with a fake model. This package only opens the real one: llamadart needs native
runtimes and model downloads, so it is only analyzed in the repo's checks and
run by hand. An option given twice stops a command (exit code 64).

## Running a match

```sh
cd llm_llamadart
dart run bin/match.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf \
  --vs careful --mode json_action --rules yes --games 20 --seed 1 --out decisions.jsonl
```

| Option | Meaning | Default |
|---|---|---|
| `--model` | GGUF model: a local path, a URL or `hf://owner/repo/file.gguf` | required |
| `--vs` | the opponent bot: any name the engine's `botByName` accepts (`greedy`, `random`, `careful`, `patient`) | `greedy` |
| `--mode` | how the model answers: `json_action`, `json_reason` or `score` | `json_action` |
| `--rules` | `yes`: the prompt includes the rules text; `no`: it leaves it out (prompt version `-short`) | `yes` |
| `--games` | number of games (to 100 points each) | `20` |
| `--seed` | seed of the first game; game `g` uses `seed + g` | `1` |
| `--out` | the decision log, overwritten | `decisions.jsonl` |
| `--device` | `cpu` or `gpu`; printed with the model and written as `device` on every log line | `cpu` |

**The first run downloads the model** (about 0.5 GB for Qwen3-0.6B Q4_K_M)
and llamadart's native runtime; both are cached for later runs. Seats
alternate: the model sits in seat 0 in even games, seat 1 in odd games. A
wrong `--vs`, `--rules` or `--device` stops the command (exit code 64) before the model
is loaded.

Answer modes:

- `json_action`: the reply is forced to `{"action": "<legal id>"}`.
- `json_reason`: the reply is forced to `{"reason": "...", "action": "<legal id>"}`, reason first.
- `score`: no text is generated; the model's next-token probabilities of the
  move letters `A`, `B`, … are renormalised and the most probable move is
  played.

A reply that names no legal move is retried once; if that fails too, the
Greedy bot plays the move for the model and the decision is logged as a
fallback. A game never stalls.

## Output

One line per game while it runs, then a summary:

```
game 1/20 seed 1: careful won 23–240
...
Qwen3.5-0.8B-Q4_K_M on cpu (score, prompt v2-short) vs careful: wins 3/20  15.0% [5.2–36.0]
points per game: model 41, careful 240  gin 0.0%  undercut 1.2%
decisions 580  fallbacks 0  games with a fallback, never counted as wins: 0
seconds per decision: mean 0.57  p95 0.70
log: decisions.jsonl
```

A game line says `model won with a fallback, not counted` when the model won
a game in which the Greedy bot made at least one of its moves.

- First line: the model, its answer mode and prompt version (`-short` with
  `--rules no`), the bot, and `wins 3/20 15.0% [5.2–36.0]`: games the model
  won by its own moves, as a share, with its 95% Wilson interval. With few
  games the interval is wide; play more games to narrow it.
- `points per game`: average points per game of each side, bonuses at game
  over included. `gin` and `undercut`: the shares of all hands played that
  the model won by gin (or big gin) and by undercutting.
- `decisions`: decisions the model made; `fallbacks`: those the Greedy bot
  made for it after two unusable replies; `games with a fallback`: games with
  at least one fallback. Such a game never counts as a win, even when the
  model won it.
- `seconds per decision`: mean and 95th percentile of the total time per
  model decision, retries included.

(The numbers above show the format, not a real result.)

## Measuring value lost

```sh
cd llm_llamadart
dart run bin/value_lost.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf \
  --positions positions.jsonl --rules yes
```

| Option | Meaning | Default |
|---|---|---|
| `--model` | GGUF model: a local path, a URL or `hf://owner/repo/file.gguf` | required |
| `--positions` | labelled positions: a file from the engine's `positions.dart` with `--teacher` | required |
| `--rules` | `yes`: the prompt includes the rules text; `no`: it leaves it out (prompt version `-short`) | `yes` |
| `--device` | `cpu` or `gpu`; printed with the model | `cpu` |

The model decides every position in `score` mode, as an `LlmPlayer` seeded
with the line's game seed, the same as in a game, so the move letters match.
A missing option, a wrong `--rules` or `--device`, a missing file or a line without the
Teacher's `values` (the message names the line) stops the command (exit code
64) before the model is loaded.

Output:

```
loading hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf on cpu (the first run downloads it)
Qwen3.5-0.8B-Q4_K_M on cpu (score, prompt v2): value lost 3.41 over 2000 positions | draw 1.20 (812) | discard 4.10 (900) | knock or gin 6.00 (288)
decisions 2000  fallbacks 0
seconds per decision: mean 0.57  p95 0.70
```

- `value lost`: the Teacher's highest value minus the value of the move the
  model played, in points, averaged over the positions; then the same for
  drawing, discarding, and decisions where a knock or gin was possible, each
  with its number of positions. A kind without positions is left out. A
  fallback counts with the value of the move Greedy played for the model.
- `decisions` and `fallbacks`, and `seconds per decision`, as in a match.

The engine's `bin/value_lost.dart --players greedy,careful` prints the same
line for bots, for comparison.

(The numbers above show the format, not a real result.)

## Letter probabilities for the training check

```sh
cd llm_llamadart
dart run bin/probs.dart --model base-F16.gguf --positions choose.prompted.jsonl \
  --rules no --count 100 --out llamadart.jsonl
```

| Option | Meaning | Default |
|---|---|---|
| `--model` | GGUF model: a local path, a URL or `hf://owner/repo/file.gguf` | required |
| `--positions` | a prompted position file (the llm package's `bin/prompts.dart`) | required |
| `--rules` | `yes`: the line's `system` text is the system message; `no`: there is none | required |
| `--count` | the first N positions of the file | `100` |
| `--out` | the output file, overwritten | required |
| `--device` | `cpu` or `gpu`; printed with the model | `cpu` |

Each position is scored in `score` mode with the line's own prompt and letter
order (`letters`, letter `A` first), and written as one line
`{"seed": …, "letters": [...], "probabilities": [...]}`, the probabilities in
letter order. `train/probs.py` writes the same lines from Python, and
`train/compare_probs.py` compares the two (see `train/README.md`, "Same
numbers on both sides"). A missing option, a wrong `--rules`, `--count` or `--device`, a
missing file or a line without `seed`, `system`, `user` or `letters` (the
message names the line) stops the command (exit code 64) before the model is
loaded.

## The log file

`--out` is a JSONL file, one JSON object per line, written as games finish:

- `"type": "decision"`: one line per model decision (bot moves are not
  logged), with the spec's fields: `game_id`, `hand_no`, `turn`, `phase`,
  `seat`, `model`, `provider` (`llama.cpp`), `device` (`cpu` or `gpu`), `prompt_version`, `mode`,
  `view` (what the model saw), `legal` and `legal_order` (the lettered order
  shown), `raw_output`, `reason`, `action`, `valid`, `retry`, `fallback`,
  `error`, `tokens`, `latency_ms` (`model` and `total`), `sampling`, `seed`
  and `position` (both hands, the stock with its top last, the discard pile).
- `"type": "game"`: one line per game with `players`, `player_types`
  (`local_llm`, `bot`), `winner` (a seat), `final_scores`, `hands` and
  `device` (`cpu` or `gpu`).

Cards are written as text (`A♠`, `10♦`), moves as action ids
(`draw stock`, `discard 7♥`).
