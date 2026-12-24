"""SPIKE (throwaway): trains a guessing network on `engine/bin/guess_games.dart` records.

--kind once: one score per card, as train_guess.py. --kind steps: deals card by card; 53 more
inputs say which hidden cards are dealt already (52) and how many are left (/10).
Games with a seed of --choose-from or more only pick the epoch."""
import argparse
import glob
import json
import sys
import time

import numpy as np
import torch

sys.path.insert(0, __file__.rsplit('/', 1)[0])
from train_guess import INPUTS, UNSEEN, suit_swaps, surprise


WIDTH = INPUTS + 12  # and what earlier hands showed: engine/bin/src/opponent_memory.dart


def load(prefixes):
    rows = np.concatenate([np.fromfile(p, np.uint8).reshape(-1, WIDTH + 16) for prefix in prefixes for p in sorted(glob.glob(prefix + '-*.bin'))])
    tail = rows[:, WIDTH:].copy().view('<i8')
    held = ((tail[:, :1] >> np.arange(52)) & 1).astype(np.uint8)
    return torch.from_numpy(rows[:, :WIDTH].copy()), torch.from_numpy(held), torch.from_numpy(tail[:, 1].copy())


def steps_loss(net, x, held, gen=None):
    """Shows a random part of the hidden cards; the rest are all right answers for the next card."""
    count = held.sum(1)
    shown_n = (torch.rand(len(x), generator=gen) * count).floor()  # 0 .. count-1
    order = torch.rand(len(x), 52, generator=gen).masked_fill(held == 0, 2).argsort(1).argsort(1)
    shown = (order < shown_n[:, None]).float()
    left = held - shown
    scores = net(torch.cat([x, shown, (left.sum(1, keepdim=True)) / 10], 1))
    scores = scores.masked_fill((x[:, UNSEEN:UNSEEN + 52] == 0) | (shown > 0), -1e9)
    return -(left * scores.log_softmax(1)).sum(1) / left.sum(1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--data', required=True, nargs='+')
    ap.add_argument('--kind', choices=['once', 'steps'], required=True)
    ap.add_argument('--choose-from', type=int, required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--hidden', type=int, default=512)
    ap.add_argument('--epochs', type=int, default=10)
    ap.add_argument('--batch', type=int, default=1024)
    ap.add_argument('--late', type=float, default=1, help='weight of positions from own turn 6 on')
    ap.add_argument('--start', help='go on from this network')
    ap.add_argument('--rate', type=float, default=1e-3)
    a = ap.parse_args()
    torch.manual_seed(1)
    x, held, seeds = load(a.data)
    # Hands the opponent has shown in full have nothing to guess.
    ok = held.sum(1) > 0
    kept = ok & (seeds >= a.choose_from)
    cx, cheld = x[kept].float() / 250, held[kept].float()
    train = (ok & (seeds < a.choose_from)).nonzero().squeeze(1)
    print(f'{len(train)} training positions, {len(cx)} choose positions', flush=True)
    extra = 53 if a.kind == 'steps' else 0
    h = a.hidden
    net = torch.nn.Sequential(torch.nn.Linear(WIDTH + extra, h), torch.nn.ReLU(), torch.nn.Linear(h, h), torch.nn.ReLU(), torch.nn.Linear(h, 52))
    if a.start:
        layers = json.load(open(a.start, encoding='utf-8'))['layers']
        if len(layers[0]['w'][0]) == INPUTS + extra:  # a network without the memory: those inputs start at 0
            layers[0]['w'] = [w[:INPUTS] + [0.0] * (WIDTH - INPUTS) + w[INPUTS:] for w in layers[0]['w']]
        for m, l in zip([m for m in net if isinstance(m, torch.nn.Linear)], layers, strict=True):
            m.load_state_dict({'weight': torch.tensor(l['w']), 'bias': torch.tensor(l['b'])})
    opt = torch.optim.AdamW(net.parameters(), lr=a.rate, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, a.epochs * (len(train) // a.batch + 1))
    swap_in, swap_cards = suit_swaps()
    swap_in = torch.cat([swap_in, torch.arange(INPUTS, WIDTH).expand(24, -1)], 1)

    def weight_of(bx):  # input 1096: both players' discards, over 30
        return 1 + (a.late - 1) * (bx[:, 52 * 21 + 4] * 30 > 11.5).float()

    def loss_of(bx, bheld, gen=None):
        return steps_loss(net, bx, bheld, gen) if a.kind == 'steps' else surprise(net(bx), bx, bheld)

    best, best_state = float('inf'), None
    for epoch in range(1, a.epochs + 1):
        start, total = time.time(), 0.0
        for idx in train[torch.randperm(len(train))].split(a.batch):
            swap = torch.randint(24, (len(idx),))
            bx = (x[idx].float() / 250).gather(1, swap_in[swap])
            bheld = held[idx].float().gather(1, swap_cards[swap])
            w = weight_of(bx)
            loss = (loss_of(bx, bheld) * w).sum() / w.sum()
            opt.zero_grad()
            loss.backward()
            opt.step()
            sched.step()
            total += loss.item() * len(idx)
        with torch.no_grad():
            gen = torch.Generator().manual_seed(7)
            each = torch.cat([loss_of(bx, bh, gen) for bx, bh in zip(cx.split(4096), cheld.split(4096))])
            w = weight_of(cx)
            chosen, plain, late = (each * w).sum().item() / w.sum().item(), each.mean().item(), each[w > 1].mean().item()
        mark = ''
        if chosen < best:
            best, best_state, mark = chosen, {k: v.clone() for k, v in net.state_dict().items()}, ' *'
        print(f'epoch {epoch:2d}/{a.epochs}  train {total / len(train):.4f}  choose {chosen:.4f}  plain {plain:.4f} late {late:.4f}  {time.time() - start:.0f} s{mark}', flush=True)
    net.load_state_dict(best_state)
    with open(a.out, 'w', encoding='utf-8') as f:
        json.dump({'layers': [{'w': m.weight.tolist(), 'b': m.bias.tolist()} for m in net if isinstance(m, torch.nn.Linear)]}, f)
    print(f'best {best:.4f}; weights in {a.out}')


if __name__ == '__main__':
    main()
