"""SPIKE (throwaway): trains the guessing network of engine/lib/src/hand_guess.dart.

Inputs come from `engine/bin/guess_data.dart`. It maximises the chance that
HandDealer deals the opponent's real hand. Games with a seed of --choose-from
or more are kept out of training; the epoch that does best on them is kept.

    .venv/bin/python net/train_guess.py --train a.jsonl b.jsonl --choose-from 1089000 --out guess.json
"""
import argparse
import itertools
import json
import time

import torch

BLOCKS = 21  # as in hand_guess.dart
INPUTS = 52 * BLOCKS + 8
UNSEEN = 4 * 52


def load(paths):
    lines = [json.loads(l) for p in paths for l in open(p, encoding='utf-8')]
    x = torch.zeros(len(lines), INPUTS)
    held = torch.zeros(len(lines), 52)
    for n, p in enumerate(lines):
        x[n, p['i']] = torch.tensor(p['f'], dtype=torch.float)
        held[n, p['h']] = 1
    return x, held, torch.tensor([p['s'] for p in lines])


def suit_swaps():
    """Where each card comes from, for each of the 24 orders of the suits."""
    cards = torch.tensor([[13 * suit + rank for suit in order for rank in range(13)]
                          for order in itertools.permutations(range(4))])
    inputs = torch.cat([at + cards for at in range(0, 52 * BLOCKS, 52)]
                       + [torch.arange(52 * BLOCKS, INPUTS).expand(24, -1)], 1)
    return inputs, cards


def surprise(scores, x, held):
    """Minus the log of the chance of the real missing cards, among all sets of
    that many unseen cards, each as likely as the product of e^score."""
    scores = scores.masked_fill(x[:, UNSEEN:UNSEEN + 52] == 0, float('-inf'))
    count = held.sum(1).long()
    # sums[:, k]: log of the added odds of every choice of k cards so far.
    sums = torch.full((len(x), 11), -1e9)
    sums[:, 0] = 0
    for card in scores.clamp(min=-1e9).unbind(1):
        sums = torch.cat([sums[:, :1], torch.logaddexp(sums[:, 1:], sums[:, :-1] + card[:, None])], 1)
    return sums.gather(1, count[:, None]).squeeze(1) - scores.masked_fill(held == 0, 0).sum(1)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--train', required=True, nargs='+')
    ap.add_argument('--choose-from', type=int, required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--hidden', type=int, default=512)
    ap.add_argument('--epochs', type=int, default=20)
    args = ap.parse_args()
    torch.manual_seed(1)

    x, held, seeds = load(args.train)
    kept = seeds >= args.choose_from
    cx, cheld = x[kept], held[kept]
    x, held = x[~kept], held[~kept]
    print(f'{len(x)} training positions, {len(cx)} choose positions, '
          f'random dealing {surprise(torch.zeros(len(cx), 52), cx, cheld).mean():.3f}', flush=True)

    h = args.hidden
    net = torch.nn.Sequential(torch.nn.Linear(INPUTS, h), torch.nn.ReLU(), torch.nn.Linear(h, h), torch.nn.ReLU(), torch.nn.Linear(h, 52))
    opt = torch.optim.AdamW(net.parameters(), lr=1e-3, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, args.epochs)
    swap_in, swap_cards = suit_swaps()
    best, best_state = float('inf'), None
    for epoch in range(1, args.epochs + 1):
        start, total = time.time(), 0.0
        for idx in torch.randperm(len(x)).split(512):
            swap = torch.randint(24, (len(idx),))
            bx, bheld = x[idx].gather(1, swap_in[swap]), held[idx].gather(1, swap_cards[swap])
            loss = surprise(net(bx), bx, bheld).mean()
            opt.zero_grad()
            loss.backward()
            opt.step()
            total += loss.item() * len(idx)
        sched.step()
        with torch.no_grad():
            chosen = surprise(net(cx), cx, cheld).mean().item()
        mark = ''
        if chosen < best:
            best, best_state, mark = chosen, {k: v.clone() for k, v in net.state_dict().items()}, ' *'
        print(f'epoch {epoch:2d}  train {total / len(x):.3f}  choose {chosen:.3f}  {time.time() - start:.0f} s{mark}', flush=True)

    net.load_state_dict(best_state)
    with open(args.out, 'w', encoding='utf-8') as f:
        json.dump({'layers': [{'w': m.weight.tolist(), 'b': m.bias.tolist()} for m in net if isinstance(m, torch.nn.Linear)]}, f)
    print(f'best {best:.3f}; weights in {args.out}')


if __name__ == '__main__':
    main()
