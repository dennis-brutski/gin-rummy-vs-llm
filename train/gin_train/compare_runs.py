"""Compares the points two runs lose on the same decisions, standard library only.

A run writes `judged.jsonl`, for each decision a line
`{"run", "run_seed", "seed", "hand", "seat", "step", "kind", "lost"}`.
"""

import json
import math
import statistics
from collections import defaultdict
from dataclasses import dataclass

KINDS = ('draw', 'discard', 'knock')
# What names a decision; the first is its game.
DECISION = ('seed', 'hand', 'seat', 'step')


@dataclass
class Difference:
    """The mean of b.lost - a.lost over decisions, and its standard error (NaN for a single game)."""

    mean: float
    error: float


@dataclass
class Comparison(Difference):
    by_run_seed: dict[int, Difference]
    by_kind: dict[str, Difference]


def read_judged(path: str) -> list[dict]:
    """The decisions of the file at `path`, blank lines skipped. Raises `ValueError` naming a line that is not one."""
    decisions = []
    with open(path, encoding='utf-8', errors='replace') as f:
        for number, text in enumerate(f, start=1):
            if not text.strip():
                continue
            try:
                line = json.loads(text)
                good = (
                    isinstance(line['run'], str)
                    and all(isinstance(line[key], int) for key in ('run_seed', *DECISION))
                    and line['kind'] in KINDS
                    and math.isfinite(line['lost'])
                )
            except (json.JSONDecodeError, KeyError, TypeError):
                good = False
            if not good:
                raise ValueError(f'{path} line {number}: not a judged decision')
            decisions.append(line)
    return decisions


def _by_decision(lines: list[dict]) -> dict[tuple, dict[int, float]]:
    """The points lost at each decision (its name and kind), by run seed."""
    lost: dict[tuple, dict[int, float]] = defaultdict(dict)
    for line in lines:
        of = lost[(*(line[key] for key in DECISION), line['kind'])]
        if line['run_seed'] in of:
            raise ValueError(f'run seed {line["run_seed"]} judged a decision of seed {line["seed"]} twice')
        of[line['run_seed']] = line['lost']
    return lost


def _difference(by_decision: dict[tuple, float]) -> Difference:
    games = defaultdict(list)
    for decision, difference in by_decision.items():
        games[decision[0]].append(difference)
    means = [statistics.fmean(of) for of in games.values()]
    error = statistics.stdev(means) / math.sqrt(len(means)) if len(means) > 1 else math.nan
    return Difference(statistics.fmean(by_decision.values()), error)


def compare(a: list[dict], b: list[dict]) -> Comparison:
    """How much more `b` loses than `a`, also for each run seed and each kind of decision.

    Averaged over the run seeds first, then over the decisions. The standard error is that of the means of whole games,
    because the decisions of one game are alike. Raises `ValueError` unless every run seed of both judged the same
    decisions.
    """
    lost_a, lost_b = _by_decision(a), _by_decision(b)
    if not lost_a or not lost_b:
        raise ValueError('a run has no decisions')
    if lost_a.keys() != lost_b.keys():
        raise ValueError(f'the runs differ in {len(lost_a.keys() ^ lost_b.keys())} decisions')
    seeds = sorted({line['run_seed'] for line in a} | {line['run_seed'] for line in b})
    for of in (*lost_a.values(), *lost_b.values()):
        if len(of) != len(seeds):
            raise ValueError(f'not every decision was judged for each of the run seeds {seeds} in both runs')

    by_seed = {s: {d: lost_b[d][s] - lost_a[d][s] for d in lost_a} for s in seeds}
    averaged = {d: statistics.fmean(by_seed[s][d] for s in seeds) for d in lost_a}
    by_kind = {kind: {d: x for d, x in averaged.items() if d[-1] == kind} for kind in KINDS}
    whole = _difference(averaged)
    return Comparison(
        whole.mean,
        whole.error,
        by_run_seed={s: _difference(of) for s, of in by_seed.items()},
        by_kind={kind: _difference(of) for kind, of in by_kind.items() if of},
    )
