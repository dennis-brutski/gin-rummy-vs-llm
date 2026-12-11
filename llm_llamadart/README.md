# gin_llm_llamadart

The llamadart adapter for `gin_llm` (`LlamadartClient`) and a PC command that
plays a local GGUF model against a bot.

The model runs on the CPU (`ComputeDevice.cpu`) with a 4096-token context and
thinking turned off. Not covered by the repo's checks: llamadart needs native
runtimes and model downloads, so this package is only analyzed there and run
by hand.

## Running a match

```sh
cd llm_llamadart
dart run bin/match.dart --model hf://unsloth/Qwen3-0.6B-GGUF/Qwen3-0.6B-Q4_K_M.gguf \
  --vs greedy --mode json_action --games 20 --seed 1 --out decisions.jsonl
```

| Option | Meaning | Default |
|---|---|---|
| `--model` | GGUF model: a local path, a URL or `hf://owner/repo/file.gguf` | required |
| `--vs` | the opponent bot: `greedy` or `random` | `greedy` |
| `--mode` | how the model answers: `json_action`, `json_reason` or `score` | `json_action` |
| `--games` | number of games (to 100 points each) | `20` |
| `--seed` | seed of the first game; game `g` uses `seed + g` | `1` |
| `--out` | the decision log, overwritten | `decisions.jsonl` |

**The first run downloads the model** (about 0.5 GB for Qwen3-0.6B Q4_K_M)
and llamadart's native runtime; both are cached for later runs. Seats
alternate: the model sits in seat 0 in even games, seat 1 in odd games.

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
game 1/20 seed 1: greedy won 23–112
...
Qwen3-0.6B-Q4_K_M (json_action) vs greedy: wins 3/20  15.0% [5.2–36.0]
decisions 1834  fallbacks 12  seconds per decision: mean 0.84  p95 1.73
log: decisions.jsonl
```

- `wins 3/20 15.0% [5.2–36.0]`: games the model won, as a share, with its 95%
  Wilson interval. With few games the interval is wide; play more games to
  narrow it.
- `decisions`: decisions the model made; `fallbacks`: those the Greedy bot
  made for it after two unusable replies.
- `seconds per decision`: mean and 95th percentile of the total time per
  model decision, retries included.

(The numbers above show the format, not a real result.)

## The log file

`--out` is a JSONL file, one JSON object per line, written as games finish:

- `"type": "decision"`: one line per model decision (bot moves are not
  logged), with the spec's fields: `game_id`, `hand_no`, `turn`, `phase`,
  `seat`, `model`, `provider` (`llama.cpp`), `prompt_version`, `mode`,
  `view` (what the model saw), `legal` and `legal_order` (the lettered order
  shown), `raw_output`, `reason`, `action`, `valid`, `retry`, `fallback`,
  `error`, `tokens`, `latency_ms` (`model` and `total`), `sampling`, `seed`
  and `position` (both hands, the stock with its top last, the discard pile).
- `"type": "game"`: one line per game with `players`, `player_types`
  (`local_llm`, `bot`), `winner` (a seat), `final_scores` and `hands`.

Cards are written as text (`A♠`, `10♦`), moves as action ids
(`draw stock`, `discard 7♥`).
