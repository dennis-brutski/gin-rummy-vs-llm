"""Can the opponent's earlier hands of a game correct the guesses of its hand? Reads the lines of engine/bin/style_dump.dart.

One number per opponent. It starts at 0 and is known only as a curve of chances over a grid; each hand that we ended by knocking,
so that its cards were shown, updates it. Two kinds are tried:
- `points`: a guessed hand with d points counts exp(-number x turns past the fourth x d): better or worse hands in general.
- `holds back`: a guessed hand that could knock (10 points or fewer) counts exp(number): opponents that knock at once cannot hold
  one for long, others can.
style_fit.py LINES.tsv
"""
import collections
import sys

import numpy as np

GRIDS = {'points': np.linspace(-.1, .1, 41), 'holds back': np.linspace(-4, 4, 41)}
KNOCK = 10
WIDTH = 5.0  # points: how near a guessed hand must be to the shown one to speak for it


def games(path):
    """name -> per game -> per hand: (who ended it, [(turn, real points, guessed points)])"""
    all_ = collections.defaultdict(lambda: collections.defaultdict(dict))
    for line in open(path):
        name, game, hand, turn, ended, *points = line.rstrip().split('\t')
        points = np.array(points, dtype=np.int16)
        h = all_[name][int(game)].setdefault(int(hand), (int(ended), []))
        h[1].append((int(turn), points[0], points[1:]))
    return {n: [list(g.values()) for g in by.values()] for n, by in all_.items()}


def weights(kind, number, turn, guessed):
    number = np.atleast_1d(number)
    e = np.outer(number, guessed <= KNOCK) * (turn > 4) if kind == 'holds back' else -np.outer(number, guessed) * max(0, turn - 4)
    w = np.exp(e - e.max(1, keepdims=True))
    return w / w.sum(1, keepdims=True)


def run(by_game, spread, kind='points', ends=(1,), fixed=None, keep=False):
    """Per position from turn 7: (chance that the opponent has 10 points or fewer, whether it has, hands it learned from, game)."""
    GRID = GRIDS[kind]
    prior = -GRID**2 / (2 * spread**2) if spread else np.where(np.abs(GRID) < 1e-9, 0, -np.inf)
    out = []
    log, learned = prior.copy(), 0
    for g, hands in enumerate(by_game):
        if not keep:
            log, learned = prior.copy(), 0
        for ended, positions in hands:
            p = np.exp(log - log.max())
            tilt = (p * GRID).sum() / p.sum() if fixed is None else fixed
            for turn, real, guessed in positions:
                if turn >= 7:
                    can = weights(kind, tilt, turn, guessed)[0] @ (guessed <= KNOCK)
                    out.append((np.clip(can, .01, .99), real <= 10, learned, g))
            turn, real, guessed = positions[-1]
            if ended in ends and turn > 4:
                near = np.exp(-((guessed - real) / WIDTH)**2 / 2) if kind == 'points' else (guessed <= KNOCK) == (real <= KNOCK)
                log = log + np.log(weights(kind, GRID, turn, guessed) @ near * .98 + .01)
                learned += 1
    return np.array(out, dtype=float)


def surprise(o):
    return -np.where(o[:, 1] > 0, np.log(o[:, 0]), np.log(1 - o[:, 0]))


def main():
    data = games(sys.argv[1])
    base = {n: run(g, 0) for n, g in data.items()}
    print('positions from own turn 7; gap = real minus expected share of hands with 10 points or fewer; surprise: less is better')
    held = dict(kind='holds back')
    tries = {'points, spread 0.02': dict(spread=.02)}
    tries |= {f'holds back, spread {s}': dict(spread=s, **held) for s in (.6, 1)}
    tries |= {f'holds back, {s}, all shown hands': dict(spread=s, ends=(0, 1), **held) for s in (.6, 1)}
    tries |= {'holds back, 1, over all games': dict(spread=1, keep=True, **held)}
    tries |= {'holds back, 1, all shown, all games': dict(spread=1, keep=True, ends=(0, 1), **held)}
    results = {k: {n: run(g, **v) for n, g in data.items()} for k, v in tries.items()}
    for k, r in {'as now': base, **results}.items():
        line = []
        for n, o in r.items():
            later = o[:, 2] >= 1 if 'same' not in k and k != 'as now' else np.ones(len(o), bool)
            gain = surprise(base[n]) - surprise(o)
            per_game = np.bincount(o[:, 3].astype(int), gain)
            error = 1.96 * np.sqrt((per_game**2).sum()) / len(o)
            line.append(f'{n.split("-")[1]} {100 * (o[later, 1] - o[later, 0]).mean():+.0f} ({1000 * gain.mean():+.0f}±{1000 * error:.0f})')
        print(f'{k:36}', '  '.join(line))
    for k in ('holds back, 1, over all games', 'holds back, 1, all shown, all games'):
        print(k, 'surprise saved in games 1-5, 6-20 and later:', '  '.join(
            f'{n.split("-")[1]} ' + '/'.join(f'{1000 * (surprise(base[n]) - surprise(o))[(o[:, 3] >= a) & (o[:, 3] < b)].mean():+.0f}' for a, b in ((0, 5), (5, 20), (20, 1e9)))
            for n, o in results[k].items()))
    print('in brackets: surprise saved per position, in thousandths. A line with a spread shows the gap after at least one shown hand')


main()
