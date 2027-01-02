"""Runs the whole reasoning trial on the graphics card, one run after the other, standard library only.

    uv run trial.py

Needs worksheets.jsonl and worksheets-choose.jsonl here, and today-train.jsonl and today-choose.jsonl for today's format.
First the settings on the 500 choosing decisions, then the main runs with three seeds. Start it again after a stop:
finished runs stay, and a stopped run starts from its beginning.
"""

import json
import os
import subprocess
import sys
import time

from gin_train.compare_runs import compare, read_judged

OUT = 'runs/ws'
RATES = ('1e-5', '3e-5', '1e-4')
SEEDS = (1, 2, 3)
FILES = ('worksheets.jsonl', 'worksheets-choose.jsonl', 'today-train.jsonl', 'today-choose.jsonl')


def done(folder):
    return os.path.exists(os.path.join(folder, 'run.json'))


def start(folder, command):
    """Runs `command` unless `folder` holds its result. A failed run ends the trial."""
    if done(folder):
        print(f'{folder}: done before', flush=True)
        return
    print(f'\n=== {time.strftime("%H:%M")} {folder}', flush=True)
    began = time.time()
    code = subprocess.run([sys.executable, *command, '--out', folder]).returncode
    if code or not done(folder):
        sys.exit(f'{folder} failed (exit {code}). Fix it, then start trial.py again.')
    print(f'=== {folder} took {(time.time() - began) / 60:.0f} minutes', flush=True)


def worksheets(fmt, rate, seed, words='own', hide='0'):
    folder = f'{OUT}/{fmt}{"-hide" if hide != "0" else ""}-{words}-{rate}-{seed}'
    start(folder, ['worksheets.py', '--train', FILES[0], '--choose', FILES[1], '--format', fmt, '--words', words,
                   '--hide', hide, '--lr', rate, '--seed', str(seed)])
    return folder


def best_rate(folders):
    """The rate whose run loses least on the choosing decisions; `folders` has one folder for each rate."""
    def lost(rate):
        with open(os.path.join(folders[rate], 'run.json'), encoding='utf-8') as f:
            return json.load(f)['judged']['lost_choose']
    best = min(folders, key=lost)
    print(', '.join(f'{rate}: {lost(rate):.2f}' for rate in folders), f'-> {best}', flush=True)
    if best in (RATES[0], RATES[-1]):
        print('The best rate is at the edge of those tried: a further one may be better.', flush=True)
    return best


def best_words(own, letters):
    """One token per piece, unless it loses more by over two standard errors on the choosing decisions."""
    d = compare(*(read_judged(os.path.join(folder, 'judged-choose.jsonl')) for folder in (letters, own)))
    words = 'letters' if d.mean > 2 * d.error else 'own'
    print(f'own words lose {d.mean:+.2f} ± {d.error:.2f} against letters -> {words}', flush=True)
    return words


def main():
    missing = [path for path in FILES if not os.path.exists(path)]
    if missing:
        sys.exit(f'missing in this folder: {", ".join(missing)}')
    move = best_rate({rate: worksheets('move', rate, 1) for rate in RATES})
    sheet = best_rate({rate: worksheets('worksheet', rate, 1) for rate in RATES})
    words = best_words(f'{OUT}/move-own-{move}-1', worksheets('move', move, 1, 'letters'))
    for seed in SEEDS:  # a whole seed at a time, so a stopped trial still compares every format
        worksheets('move', move, seed, words)
        worksheets('worksheet', sheet, seed, words)
        worksheets('values', sheet, seed, words)
        worksheets('worksheet', sheet, seed, words, '0.25')
    for seed in SEEDS:  # the slowest, and not needed to see whether reasons help
        start(f'{OUT}/today-{seed}', ['train.py', '--train', FILES[2], '--choose', FILES[3], '--values', 'raw',
                                      '--temperature', '2', '--epochs', '1', '--micro-batch', '16', '--seed', str(seed)])
    print('\nAll runs are done.')


if __name__ == '__main__':
    main()
