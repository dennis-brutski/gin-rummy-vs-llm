"""One round of learning from the search: records games of the bot against itself, then trains a network on them.

    uv run learn_round.py --plays runs/a.json --learns runs/a.json --guesser runs/guess.json \\
        --win-table runs/table.json --first-seed 5000000 --games 18000 --out runs/round-1 --device cuda

Ctrl+C is safe: the same command goes on with the first part of 1,000 games that is not finished. The last 1,000 games
only measure. --out gets round.json (what it was started with), part-000 and so on (the recordings)
and learned.json and learned.gnn. Needs no torch itself, so the repo's checks can test it.
"""
import argparse
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys

from net.build_native import CARDNET, FASTNET

HERE = pathlib.Path(__file__).resolve().parent
ENGINE = HERE.parent / 'engine'
PART = 1000
# The recordings store a seed as a 32-bit float, exact up to here.
SEED_LIMIT = 2 ** 24
TRAINING = ['--stay', '0.001', '--epochs', '20', '--half']


def parse(argv):
    ap = argparse.ArgumentParser(formatter_class=argparse.ArgumentDefaultsHelpFormatter)
    ap.add_argument('--plays', required=True, type=pathlib.Path, help='the network that plays the games')
    ap.add_argument('--learns', required=True, type=pathlib.Path, help='the network that learns; may have another width')
    ap.add_argument('--guesser', required=True, type=pathlib.Path, help='the network that deals the opponent\'s cards')
    ap.add_argument('--win-table', required=True, type=pathlib.Path, help='how often each result of a hand comes up')
    ap.add_argument('--first-seed', required=True, type=int)
    ap.add_argument('--games', type=int, default=18000)
    ap.add_argument('--out', required=True, type=pathlib.Path)
    ap.add_argument('--device', choices=('cuda', 'cpu'),
                    help='where the networks run; without it the processor plays one playout after the other')
    ap.add_argument('--jobs', type=int, help='games at the same time; 4 per processor thread with --device, else 1')
    a = ap.parse_args(argv)
    if a.games < 2 * PART or a.games % PART:
        raise SystemExit(f'--games must be a multiple of {PART} and at least {2 * PART}: the last {PART} only measure')
    if a.first_seed < 0 or a.first_seed + a.games > SEED_LIMIT:
        raise SystemExit(f'the seeds {a.first_seed} to {a.first_seed + a.games - 1} must be from 0 on and below {SEED_LIMIT}')
    return a


def started_with(a):
    """What must be the same when a round goes on: the files by their content, and the seeds."""
    files = {'--plays': a.plays, '--learns': a.learns, '--guesser': a.guesser, '--win-table': a.win_table}
    try:
        sums = {option: hashlib.sha256(path.read_bytes()).hexdigest() for option, path in files.items()}
    except OSError as e:
        raise SystemExit(f'cannot read {e.filename}: {e.strerror}') from None
    return {**sums, '--first-seed': a.first_seed, '--games': a.games}


def claim(out, now):
    """Makes the folder `out` one of a round started with `now`, or refuses if it is of another one."""
    path = out / 'round.json'
    if path.exists():
        before = json.loads(path.read_text(encoding='utf-8'))
        other = [option for option in now if before.get(option) != now[option]]
        if other:
            raise SystemExit(f'{out} was started with another {", ".join(other)}; use another --out')
        return
    out.mkdir(parents=True, exist_ok=True)
    part = out / 'round.json.part'
    part.write_text(json.dumps(now, indent=2), encoding='utf-8')
    part.replace(path)


def main(argv, run=subprocess.run):
    a = parse(argv)
    out = a.out.resolve()
    claim(out, started_with(a))
    if (out / 'learned.json').exists() and (out / 'learned.gnn').exists():
        print(f'the round is finished: {out / "learned.json"}')
        return
    parts = [out / f'part-{n:03d}' for n in range(a.games // PART)]
    try:
        record(a, out, parts, run)
        print('training', flush=True)
        run(text([sys.executable, HERE / 'net' / 'learn_from_search.py', '--data', *(p / 'games' for p in parts),
                  '--start', a.learns.resolve(), '--choose-from', a.first_seed + a.games - PART,
                  '--out', out / 'learned', '--device', a.device or 'cpu', *TRAINING]), check=True)
    except subprocess.CalledProcessError as e:
        raise SystemExit(f'{pathlib.Path(e.cmd[0]).name} stopped with exit code {e.returncode} (its message is above); '
                         'the same command goes on') from None


def text(command):
    return [str(part) for part in command]


def record(a, out, parts, run):
    missing = [(n, part) for n, part in enumerate(parts) if not part.exists()]
    if not missing:
        return
    program = out / 'search_games'
    run([os.environ.get('DART', 'dart'), 'compile', 'exe', 'bin/search_games.dart', '-o', program],
        cwd=ENGINE, check=True, stdout=subprocess.DEVNULL)
    env = {**os.environ, 'FASTNET': str(FASTNET), 'CARDNET': str(CARDNET), 'WIN_TABLE': str(a.win_table.resolve())}
    env.pop('NET_DEVICE', None)
    if a.device:
        env['NET_DEVICE'] = a.device
    jobs = a.jobs or os.cpu_count() * (4 if a.device else 1)
    half = out / 'half'
    for n, part in missing:
        print(f'part {n + 1} of {len(parts)}', flush=True)
        shutil.rmtree(half, ignore_errors=True)
        half.mkdir()
        run(text([program, a.plays.resolve(), a.guesser.resolve(), PART, a.first_seed + n * PART, jobs,
                  half / 'games']), check=True, env=env)
        # Under its real name only when it is whole.
        half.rename(part)


if __name__ == '__main__':
    try:
        main(sys.argv[1:])
    except KeyboardInterrupt:
        print('\nstopped; the same command goes on after the last finished part')
        sys.exit(130)
