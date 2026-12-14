"""Positions, training targets and value lost, standard library only."""

import json
import math
from dataclasses import dataclass

# Seeds each use may read: [low, high).
RANGES = {
    'train': (0, 9_000_000),
    'choose': (9_000_000, 9_500_000),
    'final': (9_500_000, 10_000_000),
}

# Kinds in the order of Dart's `DecisionKind`.
KINDS = ('draw', 'discard', 'knock or gin')


@dataclass
class Position:
    """A prompted position line with the Teacher's values (#77, #78)."""

    seed: int
    phase: str
    legal: list[str]
    letters: list[str]
    values: dict[str, float]
    std_errors: dict[str, float]
    system: str
    user: str


def read_positions(path: str, use: str) -> list[Position]:
    """The positions of the file at `path`, blank lines skipped.

    Raises `ValueError` naming the line for a seed outside the range of `use`
    (`train`, `choose` or `final`), a line without `values` or `letters`,
    `letters` that are not exactly the moves of `values`, or `std_errors`
    missing or without an entry for a move of `values`.
    """
    if use not in RANGES:
        raise ValueError(f'use must be one of {", ".join(RANGES)}, not {use!r}')
    low, high = RANGES[use]
    positions = []
    with open(path, encoding='utf-8') as f:
        for number, text in enumerate(f, start=1):
            if not text.strip():
                continue
            where = f'{path} line {number}'
            try:
                line = json.loads(text)
            except json.JSONDecodeError:
                raise ValueError(f'{where}: not JSON') from None
            if not isinstance(line, dict):
                raise ValueError(f'{where}: not a JSON object')
            for key in ('values', 'letters'):
                if key not in line:
                    raise ValueError(f'{where}: no {key}')
            seed = line.get('seed')
            if not isinstance(seed, int) or not low <= seed < high:
                raise ValueError(
                    f'{where}: seed {seed} is outside {low}–{high - 1} for {use}'
                )
            values = line['values']
            letters = line['letters']
            if len(letters) != len(set(letters)) or set(letters) != set(values):
                raise ValueError(f'{where}: letters are not the moves of values')
            std_errors = line.get('std_errors')
            if not isinstance(std_errors, dict) or not set(values) <= set(std_errors):
                raise ValueError(f'{where}: std_errors do not cover the moves of values')
            positions.append(
                Position(
                    seed=seed,
                    phase=line.get('phase', ''),
                    legal=list(line.get('legal', [])),
                    letters=list(letters),
                    values={k: float(v) for k, v in values.items()},
                    std_errors={k: float(v) for k, v in std_errors.items()},
                    system=line.get('system', ''),
                    user=line.get('user', ''),
                )
            )
    return positions


def move_values(p: Position, values: str) -> list[float]:
    """The moves' values in letter order: `raw`, or `cautious` (value − 2 × std error)."""
    if values == 'raw':
        return [p.values[m] for m in p.letters]
    if values == 'cautious':
        return [p.values[m] - 2 * p.std_errors[m] for m in p.letters]
    raise ValueError(f'values must be raw or cautious, not {values!r}')


def target(
    p: Position, *, temperature: float, kind: str = 'values', values: str = 'raw'
) -> list[float]:
    """The training target in letter order, summing to 1.

    `values`: softmax of the move values over `temperature` (in points);
    `best`: all weight on the highest, the first in letter order on a tie.
    """
    vs = move_values(p, values)
    top = max(vs)
    if kind == 'best':
        best = vs.index(top)
        return [1.0 if i == best else 0.0 for i in range(len(vs))]
    if kind != 'values':
        raise ValueError(f'kind must be values or best, not {kind!r}')
    weights = [math.exp((v - top) / temperature) for v in vs]
    total = sum(weights)
    return [w / total for w in weights]


def micro_batches(lengths: list[int], size: int) -> list[list[int]]:
    """The indices of `lengths`, shortest first, in lists of `size` (the last may be smaller).

    Prompts of similar length share a micro-batch, so little is padded. Equal lengths keep
    their order.
    """
    by_length = sorted(range(len(lengths)), key=lengths.__getitem__)
    return [by_length[start : start + size] for start in range(0, len(by_length), size)]


def value_lost(p: Position, letter: int) -> float:
    """The highest raw value minus the raw value of `p.letters[letter]`."""
    return max(p.values.values()) - p.values[p.letters[letter]]


def decision_kind(p: Position) -> str:
    """`knock or gin` if one is legal, else `draw` in the upcard and draw phases, else `discard`."""
    if any(m.startswith(('knock', 'gin', 'big gin')) for m in p.legal):
        return 'knock or gin'
    return 'draw' if p.phase in ('upcard', 'draw') else 'discard'


def value_lost_line(player: str, lost: list[tuple[str, float]]) -> str:
    """The text of Dart's `valueLostLine`:
    `x: value lost 3.00 over 3 positions | draw 1.50 (2) | knock or gin 6.00 (1)`."""

    def mean(xs: list[float]) -> str:
        return f'{sum(xs) / len(xs):.2f}' if xs else '0.00'

    parts = [f'{player}: value lost {mean([v for _, v in lost])} over {len(lost)} positions']
    for kind in KINDS:
        of = [v for k, v in lost if k == kind]
        if of:
            parts.append(f'{kind} {mean(of)} ({len(of)})')
    return ' | '.join(parts)
