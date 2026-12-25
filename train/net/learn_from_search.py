"""The network learns from the search's values, as engine/bin/search_games.dart records them. ../learn_round.py runs it.

Makes the moves the search found better more likely, by as much as they are better, and --stay keeps
the network near the one it starts from. The values enter the loss linearly, so their noise averages
out. Games with a seed of --choose-from or more only measure: there, on deals the network never saw,
"gain" is the chance to win of its best move minus that of the starting network's best move.

The recordings stay in main memory, and each batch goes to --device: a round does not fit into 10 GB."""
import argparse
import glob
import math
import pathlib
import time

import numpy as np
import torch

from export_bin import export
from layout import INPUTS, OUTPUTS, suit_swaps
from networks import linears, load_actor, network, replace, save_json

ROW = INPUTS + OUTPUTS + 2


def load(prefixes):
    """Inputs, values, picked moves and seeds of all recordings, read into one block: there is no room for a copy."""
    paths = [pathlib.Path(p) for prefix in prefixes for p in sorted(glob.glob(glob.escape(prefix) + '-*.bin'))]
    sizes = [p.stat().st_size for p in paths]
    for path, size in zip(paths, sizes):
        if size % (4 * ROW):
            raise SystemExit(f'{path} is not whole')
    if not sum(sizes):
        raise SystemExit(f'no recordings at {" ".join(prefixes)}')
    rows = np.empty(sum(sizes) // 4, np.float32)
    at = 0
    for path, size in zip(paths, sizes):
        rows[at:at + size // 4] = np.fromfile(path, np.float32)
        at += size // 4
    t = torch.from_numpy(rows.reshape(-1, ROW))
    return t[:, :INPUTS], t[:, INPUTS:INPUTS + OUTPUTS], t[:, -2].long(), t[:, -1].long()


def scores(net, x, values):
    return net(x).masked_fill(values < -1.5, -1e9)


def objective(new, old, values, stay):
    """The average value of the moves played out, minus `stay` times the distance from the old network."""
    logs, before = new.log_softmax(1), old.log_softmax(1)
    played = values >= 0
    chance = logs.masked_fill(~played, -1e9).softmax(1)
    gain = (chance * values.clamp(min=0)).sum(1) * played.any(1)
    moved = (before.exp() * (before - logs)).sum(1)
    return gain - stay * moved


# Two moves of equal chance, the second better: the gradient must raise it.
_n = torch.zeros(1, 3, requires_grad=True)
objective(_n + torch.tensor([[0, 0, -1e9]]), torch.tensor([[0, 0, -1e9]]), torch.tensor([[.4, .6, -2]]), .1).sum().backward()
assert _n.grad[0, 1] > 0 > _n.grad[0, 0]


def widen(net, width):
    """The same network with more neurons per hidden layer. It plays the same: the old neurons ignore the new ones."""
    layers = linears(net)
    wide = network([layers[0].in_features] + [width] * (len(layers) - 1) + [layers[-1].out_features])
    with torch.no_grad():
        for i, (m, l) in enumerate(zip(linears(wide), layers)):
            rows, columns = l.weight.shape
            if i:
                m.weight[:rows, columns:] = 0
            m.weight[:rows, :columns] = l.weight
            m.bias[:rows] = l.bias
    return wide


_a, _x = network([5, 4, 4, 3]), torch.randn(9, 5)
assert torch.allclose(_a(_x), widen(_a, 7)(_x), atol=1e-5)


def measure(new, old, values, seeds):
    """Gain in points of win chance per decision played out, its error by game, and how often the move changes."""
    a, b = new.argmax(1, keepdim=True), old.argmax(1, keepdim=True)
    va, vb = values.gather(1, a).squeeze(1), values.gather(1, b).squeeze(1)
    ok = (va >= 0) & (vb >= 0)
    lost = ((values >= 0).any(1) & ~ok).float().sum() / (values >= 0).any(1).sum()
    diff = torch.where(ok, va - vb, torch.zeros_like(va)) * 100
    _, game = seeds.unique(return_inverse=True)
    n = (values >= 0).any(1).sum()
    mean = diff.sum() / n
    per_game = torch.zeros(int(game.max()) + 1).index_add_(0, game, diff - mean * (values >= 0).any(1))
    return mean.item(), 1.96 * per_game.square().sum().sqrt().item() / n.item(), (a != b).float().mean().item(), lost.item()


def main():
    ap = argparse.ArgumentParser(formatter_class=argparse.ArgumentDefaultsHelpFormatter)
    ap.add_argument('--data', required=True, nargs='+')
    ap.add_argument('--start', required=True, type=pathlib.Path, help='.json or .gnn')
    ap.add_argument('--choose-from', type=int, required=True)
    ap.add_argument('--out', required=True, help='without its ending; writes .json and .gnn')
    ap.add_argument('--stay', type=float, default=0.02)
    ap.add_argument('--lr', type=float, default=3e-4)
    ap.add_argument('--share', type=float, default=1, help='of the training games to use')
    ap.add_argument('--epochs', type=int, default=8)
    ap.add_argument('--batch', type=int, default=2048)
    ap.add_argument('--width', type=int, help='neurons per hidden layer, if more than in --start')
    ap.add_argument('--half', action='store_true', help='bfloat16; on a processor only faster with avx512_bf16')
    ap.add_argument('--device', choices=('cuda', 'cpu'), default='cpu')
    ap.add_argument('--threads', type=int, default=6)
    a = ap.parse_args()
    if a.device == 'cuda' and not torch.cuda.is_available():
        raise SystemExit('--device cuda, but PyTorch finds no usable NVIDIA graphics card')
    torch.set_num_threads(a.threads)
    torch.manual_seed(1)
    x, values, picked, seeds = load(a.data)
    old, net = load_actor(a.start), load_actor(a.start)
    if a.width:
        net = widen(net, a.width)
    old, net = old.to(a.device), net.to(a.device)
    kept = seeds >= a.choose_from
    cx, cv, cs = x[kept], values[kept], seeds[kept]
    first = seeds.min()
    train = (seeds < first + a.share * (a.choose_from - first)).nonzero().squeeze(1)
    print(f'{len(train)} training decisions, {len(cx)} to measure', flush=True)

    def all_scores(n):
        with torch.no_grad():
            return torch.cat([scores(n, bx.to(a.device), bv.to(a.device)).cpu()
                              for bx, bv in zip(cx.split(8192), cv.split(8192))])

    before = all_scores(old)
    searched = (cv >= 0).any(1)
    with torch.no_grad():
        differ = (before.argmax(1) != picked[kept])[searched].float().mean().item()
    print(f'the search left the network\'s move in {100 * differ:.1f}% of the decisions it played out', flush=True)
    opt = torch.optim.Adam(net.parameters(), lr=a.lr)
    steps = a.epochs * math.ceil(len(train) / a.batch)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, steps)
    swap_in, swap_out = (torch.tensor(swaps, device=a.device) for swaps in suit_swaps())
    for epoch in range(1, a.epochs + 1):
        began, total = time.time(), 0.0
        for idx in train[torch.randperm(len(train))].split(a.batch):
            swap = torch.randint(len(swap_in), (len(idx),)).to(a.device)
            bx, bv = x[idx].to(a.device).gather(1, swap_in[swap]), values[idx].to(a.device).gather(1, swap_out[swap])
            # Half precision for the matrix products is about twice as fast; the loss needs the full one.
            with torch.autocast(a.device, torch.bfloat16, enabled=a.half):
                with torch.no_grad():
                    bold = scores(old, bx, bv)
                new = scores(net, bx, bv)
            loss = -objective(new.float(), bold.float(), bv, a.stay).mean()
            opt.zero_grad()
            loss.backward()
            opt.step()
            sched.step()
            total += loss.item() * len(idx)
        gain, error, changed, lost = measure(all_scores(net), before, cv, cs)
        print(f'epoch {epoch}/{a.epochs}  loss {total / len(train):.5f}  gain {gain:+.3f} ± {error:.3f}  '
              f'moves changed {100 * changed:.1f}%, to one not played out {100 * lost:.2f}%  {time.time() - began:.0f} s', flush=True)
    save_json(net, pathlib.Path(a.out + '.json'))
    replace(pathlib.Path(a.out + '.gnn'), lambda part: export(a.out + '.json', part))


if __name__ == '__main__':
    main()
