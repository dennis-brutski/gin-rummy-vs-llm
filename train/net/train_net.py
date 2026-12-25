"""SPIKE (throwaway): trains the small network of engine/lib/src/bots/net_player.dart.

Inputs come from `engine/bin/net_data.dart`. The target is the softmax of the
cautious values (value − 2 × std error) over the temperature, as for the LLM.
After each epoch it prints value lost on the choose set (highest raw value
minus the raw value of the move it picks) and keeps the best epoch's weights.

    .venv/bin/python net/train_net.py --train net-train-200k-meld.jsonl \
        --choose net-choose-meld.jsonl --out net-200k.json
"""
import argparse
import json
import time

import torch

from columns import read_columns
from layout import CAREFUL_MOVE, INPUTS, KNOCK_OR_GIN, OUTPUTS, suit_swaps


def tensor(column):
    """`column` of columns.py as a tensor on the same memory."""
    dtype = {'q': torch.int64, 'd': torch.float64}[column.typecode]
    # frombuffer refuses an empty buffer.
    return torch.frombuffer(column, dtype=dtype) if column else torch.empty(0, dtype=dtype)


def load(path):
    c = read_columns(path)
    x = torch.zeros(c.rows, INPUTS)
    x[tensor(c.input_row), tensor(c.input)] = tensor(c.input_value).float()
    moves = tensor(c.move_row), tensor(c.move)
    legal = torch.zeros(c.rows, OUTPUTS, dtype=torch.bool)
    legal[moves] = True
    # Each a 32-bit float before the subtraction: the trained weights were made with these roundings.
    value, std_error = tensor(c.value).float(), tensor(c.std_error).float()
    raw = torch.full((c.rows, OUTPUTS), float('-inf'))
    raw[moves] = value
    cautious = torch.full((c.rows, OUTPUTS), float('-inf'))
    cautious[moves] = value - 2 * std_error
    return x, legal, raw, cautious


def value_lost(net, x, legal, raw):
    with torch.no_grad():
        scores = net(x).masked_fill(~legal, float('-inf'))
        picked = raw.gather(1, scores.argmax(1, keepdim=True)).squeeze(1)
        return (raw.max(1).values - picked).mean().item()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--train', required=True)
    ap.add_argument('--choose', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--hidden', type=int, default=512)
    ap.add_argument('--layers', type=int, default=2)
    ap.add_argument('--epochs', type=int, default=30)
    ap.add_argument('--lr', type=float, default=1e-3)
    ap.add_argument('--temperature', type=float, default=2.0)
    ap.add_argument('--batch', type=int, default=512)
    ap.add_argument('--deviate-weight', type=float, default=1.0, help="weight of positions where the Teacher's pick is not Careful's move")
    ap.add_argument('--knock-weight', type=float, default=1.0, help='weight of positions that offer a knock or gin')
    ap.add_argument('--swap-suits', action='store_true', help='swap the suits at random each time a position is seen')
    args = ap.parse_args()
    torch.manual_seed(1)

    x, legal, _, cautious = load(args.train)
    cx, clegal, craw, _ = load(args.choose)
    target = torch.softmax(cautious / args.temperature, 1)  # 0 off the legal moves
    weight = 1 + (args.knock_weight - 1) * legal[:, KNOCK_OR_GIN].any(1).float()
    deviates = cautious.argmax(1) != x[:, CAREFUL_MOVE].argmax(1)
    weight = weight * (1 + (args.deviate_weight - 1) * deviates.float())
    print(f'{len(x)} training positions, {len(cx)} choose positions')

    sizes = [INPUTS] + [args.hidden] * args.layers + [OUTPUTS]
    mods = []
    for i in range(len(sizes) - 1):
        mods.append(torch.nn.Linear(sizes[i], sizes[i + 1]))
        if i < len(sizes) - 2:
            mods.append(torch.nn.ReLU())
    net = torch.nn.Sequential(*mods)
    opt = torch.optim.AdamW(net.parameters(), lr=args.lr, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, args.epochs)

    swap_in, swap_out = (torch.tensor(swaps) for swaps in suit_swaps())
    best, best_state = float('inf'), None
    for epoch in range(1, args.epochs + 1):
        start, total = time.time(), 0.0
        net.train()
        for idx in torch.randperm(len(x)).split(args.batch):
            bx, blegal, btarget = x[idx], legal[idx], target[idx]
            if args.swap_suits:
                swap = torch.randint(len(swap_in), (len(idx),))
                bx = bx.gather(1, swap_in[swap])
                blegal, btarget = (t.gather(1, swap_out[swap]) for t in (blegal, btarget))
            logp = torch.log_softmax(net(bx).masked_fill(~blegal, float('-inf')), 1)
            # Cross entropy to the target; off the legal moves the target is 0.
            loss = -(weight[idx] * (btarget * logp.masked_fill(~blegal, 0)).sum(1)).mean()
            opt.zero_grad()
            loss.backward()
            opt.step()
            total += loss.item() * len(idx)
        sched.step()
        net.eval()
        lost = value_lost(net, cx, clegal, craw)
        mark = ''
        if lost < best:
            best, best_state, mark = lost, {k: v.clone() for k, v in net.state_dict().items()}, ' *'
        print(f'epoch {epoch:2d}  loss {total / len(x):.4f}  value lost {lost:.3f}  {time.time() - start:.0f} s{mark}', flush=True)

    net.load_state_dict(best_state)
    layers = [m for m in net if isinstance(m, torch.nn.Linear)]
    with open(args.out, 'w', encoding='utf-8') as f:
        json.dump({'layers': [{'w': m.weight.tolist(), 'b': m.bias.tolist()} for m in layers]}, f)
    print(f'best value lost {best:.3f}; weights in {args.out}')


if __name__ == '__main__':
    main()
