"""Compares two letter-probability files (from probs.py and probs.dart), standard library only.

    python3 compare_probs.py python.jsonl llamadart.jsonl [--tolerance 0.01]

Pairs the lines by seed. Prints the largest difference of any probability and
the positions above the tolerance, with their seeds. Exits 0 if there are none,
1 if there are some, 2 if a seed is in one file only, its letters differ, a
probability is not finite (NaN or infinite), or a file cannot be read.
"""

import argparse
import json
import math
import sys


class Mismatch(Exception):
    """The files do not hold the same positions and letters."""


def read(path: str) -> dict[int, dict]:
    """The lines of `path` by seed; blank lines skipped."""
    lines = {}
    with open(path, encoding='utf-8') as f:
        for number, text in enumerate(f, start=1):
            if not text.strip():
                continue
            where = f'{path} line {number}'
            try:
                line = json.loads(text)
                seed = line['seed']
                letters = list(line['letters'])
                probabilities = [float(x) for x in line['probabilities']]
            except (json.JSONDecodeError, KeyError, TypeError, ValueError):
                raise Mismatch(f'{where}: not a line with seed, letters and probabilities') from None
            if not all(math.isfinite(x) for x in probabilities):
                raise Mismatch(f'{where}: seed {seed} has a probability that is not a finite number')
            if len(letters) != len(probabilities):
                raise Mismatch(f'{where}: {len(letters)} letters but {len(probabilities)} probabilities')
            if seed in lines:
                raise Mismatch(f'{where}: seed {seed} appears twice')
            lines[seed] = {'letters': letters, 'probabilities': probabilities}
    return lines


def differences(a: dict[int, dict], b: dict[int, dict]) -> dict[int, float]:
    """The largest difference of each seed's probabilities, in the order of `a`."""
    for seed in a:
        if seed not in b:
            raise Mismatch(f'seed {seed} is only in the first file')
    for seed in b:
        if seed not in a:
            raise Mismatch(f'seed {seed} is only in the second file')
    result = {}
    for seed, x in a.items():
        y = b[seed]
        if x['letters'] != y['letters']:
            raise Mismatch(f'seed {seed}: the letters differ: {x["letters"]} and {y["letters"]}')
        result[seed] = max(
            (abs(p - q) for p, q in zip(x['probabilities'], y['probabilities'])),
            default=0.0,
        )
    return result


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description='Compare two letter-probability files.')
    parser.add_argument('a', help='first file, e.g. from probs.py')
    parser.add_argument('b', help='second file, e.g. from probs.dart')
    parser.add_argument('--tolerance', type=float, default=0.01, help='largest allowed difference (0.01)')
    args = parser.parse_args(argv)
    try:
        diffs = differences(read(args.a), read(args.b))
    except (Mismatch, OSError) as e:
        print(e)
        return 2
    largest = max(diffs.values(), default=0.0)
    above = [seed for seed, d in diffs.items() if d > args.tolerance]
    print(f'positions {len(diffs)}  largest difference {largest:.4f}')
    print(f'above {args.tolerance}: {len(above)}')
    for seed in above:
        print(f'  seed {seed}: {diffs[seed]:.4f}')
    return 1 if above else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
