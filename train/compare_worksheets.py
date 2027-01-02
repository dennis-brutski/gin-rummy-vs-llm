"""Compares the points that runs lose on the same decisions, standard library only.

    python3 compare_worksheets.py move/ worksheet/ [...]

Each argument is a `judged.jsonl` or a folder with one. Lines with the same `run` belong together, so a run may be
spread over several files, such as one for each run seed. Prints each run's mean, and for each pair of runs the
difference with its standard error, also by run seed and by kind of decision. Exits 2 if the runs judged different
decisions or a file cannot be read.
"""

import argparse
import itertools
import os
import sys

from gin_train.compare_runs import DECISION, Difference, compare, read_judged


def amount(d: Difference) -> str:
    return f'{abs(d.mean):.2f} ± {d.error:.2f} {"more" if d.mean > 0 else "less"}'


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description='Compare the points that runs lose.')
    parser.add_argument('judged', nargs='+', help="a run's judged.jsonl, or its folder")
    args = parser.parse_args(argv)
    runs: dict[str, list[dict]] = {}
    try:
        for path in args.judged:
            for line in read_judged(os.path.join(path, 'judged.jsonl') if os.path.isdir(path) else path):
                runs.setdefault(line['run'], []).append(line)
        if len(runs) < 2:
            raise ValueError(f'two runs are needed, not {len(runs)}')
        pairs = [(a, b, compare(runs[a], runs[b])) for a, b in itertools.combinations(runs, 2)]
    except (OSError, ValueError) as e:
        print(e)
        return 2
    for run, lines in runs.items():
        # Every run seed judged the same decisions, so this is the mean over the seeds and then the decisions.
        mean = sum(line['lost'] for line in lines) / len(lines)
        decisions = len({tuple(line[key] for key in DECISION) for line in lines})
        print(f'{run}: loses {mean:.2f} over {decisions} decisions')
    for a, b, result in pairs:
        print(f'{b} loses {amount(result)} than {a}')
        for seed, d in result.by_run_seed.items():
            print(f'  run seed {seed}: {amount(d)}')
        for kind, d in result.by_kind.items():
            print(f'  {kind}: {amount(d)}')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
