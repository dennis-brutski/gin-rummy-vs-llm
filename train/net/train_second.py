"""SPIKE (throwaway): the "second opinion" network learns from engine/bin/second_games.dart how likely each move wins
the game, given both hands. Inputs: both players' netFeatures; output per move: the logit of the chance to win.
Games with a seed of --choose-from or more only measure."""
import argparse
import glob
import math
import pathlib
import sys
import time

import numpy as np
import torch

sys.path.insert(0, __file__.rsplit('/', 1)[0])
from self_play import network, save_json
from train_net import INPUTS, OUTPUTS, suit_swaps

ROW = np.dtype([('x', 'u1', 2 * INPUTS), ('move', '<u2', 6), ('won', '<u2', 6), ('seed', '<i8')])


def load(prefix):
    maps = [np.memmap(p, ROW, 'r') for p in sorted(glob.glob(prefix + '-*.bin'))]
    n = sum(map(len, maps))
    out = [torch.empty((n, 2 * INPUTS), dtype=torch.uint8), torch.empty((n, 6), dtype=torch.int64), torch.empty((n, 6)), torch.empty(n, dtype=torch.int64)]
    at = 0
    for m in maps:
        for part in (m[i:i + 100000] for i in range(0, len(m), 100000)):
            to = slice(at, at + len(part))
            out[0][to] = torch.from_numpy(np.array(part['x']))
            out[1][to] = torch.from_numpy(part['move'].astype(np.int64))
            out[2][to] = torch.from_numpy(part['won'].astype(np.float32) / 60000)
            out[3][to] = torch.from_numpy(np.array(part['seed']))
            at += len(part)
    return out


def errors(net, x, move, won):
    """Squared errors per position: of the moves' average, and of each move against that average."""
    there = move < OUTPUTS
    n = there.sum(1)
    off = (net(x).gather(1, move.clamp(max=OUTPUTS - 1)).sigmoid() - won) * there
    mean = off.sum(1) / n
    return mean.square(), ((off - mean[:, None]).square() * there).sum(1) / n


def main():
    ap = argparse.ArgumentParser(formatter_class=argparse.ArgumentDefaultsHelpFormatter)
    ap.add_argument('--data', required=True)
    ap.add_argument('--choose-from', type=int, required=True)
    ap.add_argument('--out', required=True, help='a .json')
    ap.add_argument('--hidden', type=int, default=512)
    ap.add_argument('--lr', type=float, default=1e-3)
    ap.add_argument('--between', type=float, default=4, help='weight of the differences between the moves')
    ap.add_argument('--epochs', type=int, default=8)
    ap.add_argument('--batch', type=int, default=2048)
    ap.add_argument('--threads', type=int, default=10)
    a = ap.parse_args()
    torch.set_num_threads(a.threads)
    torch.manual_seed(1)
    x, move, won, seeds = load(a.data)
    kept = (seeds >= a.choose_from).nonzero().squeeze(1)
    train = (seeds < a.choose_from).nonzero().squeeze(1)
    net = network([2 * INPUTS, a.hidden, a.hidden, OUTPUTS])
    ins, outs = suit_swaps()
    ins = torch.cat([ins, ins + INPUTS], 1)
    to = torch.cat([outs.argsort(1), torch.full((len(outs), 1), OUTPUTS)], 1)  # where each move goes; the last: none
    # A swapped input's own-hand card and the move that discards it must be the same card.
    probe = torch.zeros(2 * INPUTS)
    probe[17] = 1
    assert all(probe[ins[s]].argmax() == to[s, 3 + 17] - 3 for s in range(len(ins)))

    def measure():
        with torch.no_grad():
            e = [errors(net, x[i].float() / 250, move[i], won[i]) for i in kept.split(8192)]
        return [torch.cat(t).mean().item() for t in zip(*e)]

    # What always saying the average would miss.
    there = move[kept] < OUTPUTS
    avg = (won[kept] * there).sum(1) / there.sum(1)
    print(f'{len(train)} training positions, {len(kept)} to measure; without a network: level {avg.var():.5f}, '
          f'between moves {(((won[kept] - avg[:, None]).square() * there).sum(1) / there.sum(1)).mean():.6f}', flush=True)
    opt = torch.optim.AdamW(net.parameters(), lr=a.lr, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, a.lr, total_steps=a.epochs * math.ceil(len(train) / a.batch), pct_start=.05)
    for epoch in range(1, a.epochs + 1):
        began, total = time.time(), 0.0
        for idx in train[torch.randperm(len(train))].split(a.batch):
            swap = torch.randint(len(ins), (len(idx),))
            level, between = errors(net, (x[idx].float() / 250).gather(1, ins[swap]),
                                    to[swap].gather(1, move[idx].clamp(max=OUTPUTS)), won[idx])
            loss = (level + a.between * between).mean()
            opt.zero_grad()
            loss.backward()
            opt.step()
            sched.step()
            total += loss.item() * len(idx)
        level, between = measure()
        print(f'epoch {epoch}/{a.epochs}  loss {total / len(train):.5f}  level {level:.5f}  between moves {between:.6f}  {time.time() - began:.0f} s', flush=True)
        save_json(net, pathlib.Path(a.out))


if __name__ == '__main__':
    main()
