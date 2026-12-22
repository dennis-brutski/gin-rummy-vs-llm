"""SPIKE (throwaway): the small network gets stronger by playing itself (PPO).

    .venv/bin/python net/self_play.py --out runs/self-play-1

Starts from E2. Each round it plays games against itself and older versions
(engine/bin/self_play.dart), then makes the moves that did better than
expected more likely. "Expected" comes from a second network, the critic,
which also sees the opponent's hand; it is only used in training.

Prints a line per round, and every --check-every rounds the wins against the
starting network and Careful. Ctrl+C is safe: the
same command goes on where it stopped. --out gets log.txt, checkpoint.pt,
latest.json and best.json (weights for `net:<path>` in evaluate.dart).
"""
import argparse
import json
import math
import os
import pathlib
import shutil
import struct
import subprocess
import time

import numpy as np
import torch

HERE = pathlib.Path(__file__).resolve().parent
ENGINE = HERE.parent.parent / 'engine'
OUTPUTS = 160
INPUTS = 640
CRITIC_INPUTS = INPUTS + 54  # criticExtras in self_play_command.dart
GAIN_SCALE = 5  # a hand moves the chance to win by about 0.2


def network(sizes):
    mods = []
    for i in range(len(sizes) - 1):
        mods.append(torch.nn.Linear(sizes[i], sizes[i + 1]))
        if i < len(sizes) - 2:
            mods.append(torch.nn.ReLU())
    return torch.nn.Sequential(*mods)


def linears(net):
    return [m for m in net if isinstance(m, torch.nn.Linear)]


def load_actor(path):
    layers = json.load(open(path, encoding='utf-8'))['layers']
    net = network([len(layers[0]['w'][0])] + [len(l['b']) for l in layers])
    with torch.no_grad():
        for m, l in zip(linears(net), layers):
            m.weight.copy_(torch.tensor(l['w']))
            m.bias.copy_(torch.tensor(l['b']))
    return net


def replace(path, write):
    """Writes a file whole or not at all, so that a stop leaves the old one."""
    part = path.with_name(path.name + '.part')
    write(part)
    os.replace(part, path)


def save_json(net, path):
    layers = [{'w': m.weight.tolist(), 'b': m.bias.tolist()} for m in linears(net)]
    replace(path, lambda p: p.write_text(json.dumps({'layers': layers}), encoding='utf-8'))


def save_gnn(net, path):
    """The GNN1 file of export_bin.py."""
    layers = linears(net)
    out = [b'GNN1', struct.pack('<I', len(layers))]
    for m in layers:
        out += [struct.pack('<II', *m.weight.shape)]
        out += [t.detach().numpy().astype('<f4').tobytes() for t in (m.weight, m.bias)]
    replace(path, lambda p: p.write_bytes(b''.join(out)))


def play(program, net, opponents, games, seed, jobs, out=None):
    command = [program, '--net', net, '--opponents', ','.join(map(str, opponents)),
               '--games', games, '--seed', seed, '--jobs', jobs]
    if out:
        command += ['--out', out]
    # stderr stays on the terminal: it carries the live game counter.
    done = subprocess.run([str(c) for c in command], stdout=subprocess.PIPE, text=True)
    if done.returncode:
        raise SystemExit('the games stopped with an error (above)')
    return json.loads(done.stdout)


def read(folder, jobs):
    """The decisions of all jobs, in the order _Record.toBytes writes them."""
    parts = []
    for job in range(jobs):
        raw, at = (folder / f'{job}.bin').read_bytes(), 12
        decisions, inputs, moves = struct.unpack_from('<III', raw)
        part = []
        for kind, count in (('<f4', inputs), ('<f4', decisions), ('<f4', decisions),
                            ('<u2', inputs), ('<u2', decisions),
                            ('u1', moves), ('u1', decisions), ('u1', decisions), ('u1', decisions)):
            part.append(np.frombuffer(raw, kind, count, at))
            at += part[-1].nbytes
        assert at == len(raw)
        parts.append(part)
    values, log_chance, gain, inputs, input_counts, moves, move_counts, picked, last = (
        np.concatenate(p) for p in zip(*parts))
    return {
        'values': torch.from_numpy(values), 'inputs': torch.from_numpy(inputs.astype(np.int64)),
        'input_ends': torch.from_numpy(np.concatenate([[0], np.cumsum(input_counts, dtype=np.int64)])),
        'moves': torch.from_numpy(moves.astype(np.int64)),
        'move_ends': torch.from_numpy(np.concatenate([[0], np.cumsum(move_counts, dtype=np.int64)])),
        'picked': torch.from_numpy(picked.astype(np.int64)),
        'log_chance': torch.from_numpy(log_chance),
        'gain': gain * GAIN_SCALE, 'last': last,
    }


def rows_of(ends, idx):
    """For the decisions `idx`: the row and the place of each of their entries."""
    counts = ends[idx + 1] - ends[idx]
    rows = torch.repeat_interleave(torch.arange(len(idx)), counts)
    starts = torch.repeat_interleave(ends[idx] - (counts.cumsum(0) - counts), counts)
    return rows, starts + torch.arange(len(rows))


def batch(data, idx):
    x = torch.zeros(len(idx), CRITIC_INPUTS)
    rows, at = rows_of(data['input_ends'], idx)
    x[rows, data['inputs'][at]] = data['values'][at]
    legal = torch.zeros(len(idx), OUTPUTS, dtype=torch.bool)
    rows, at = rows_of(data['move_ends'], idx)
    legal[rows, data['moves'][at]] = True
    return x, legal


def log_chances(actor, x, legal):
    return torch.log_softmax(actor(x[:, :INPUTS]).masked_fill(~legal, -1e9), 1)


def advantages(gain, last, value, lam):
    """How much better each decision turned out than expected (GAE, no discount)."""
    out, after, next_value = [0.0] * len(gain), 0.0, 0.0
    for i in range(len(gain) - 1, -1, -1):
        if last[i]:
            after = next_value = 0.0
        after = gain[i] + next_value - value[i] + lam * after
        out[i], next_value = after, value[i]
    return out


# Two hands: lam 1 gives the result minus the expectation, lam 0 the next step only.
assert advantages([0, 1, -1], [0, 1, 1], [.5, .25, 0], 1) == [.5, .75, -1]
assert advantages([0, 1, -1], [0, 1, 1], [.5, .25, 0], 0) == [-.25, .75, -1]


def duration(seconds):
    minutes = round(seconds / 60)
    return f'{seconds:.0f} s' if seconds < 60 else f'{minutes} min' if minutes < 60 else f'{minutes // 60} h {minutes % 60:02d} min'


def learn(data, actor, critic, actor_opt, critic_opt, args, train_actor, entropy_weight):
    n = len(data['picked'])
    with torch.no_grad():
        value, chance = [], []
        for idx in torch.arange(n).split(16384):
            x, legal = batch(data, idx)
            value.append(critic(x).squeeze(1))
            chance.append(log_chances(actor, x, legal).gather(1, data['picked'][idx, None]).squeeze(1))
        value, chance = torch.cat(value), torch.cat(chance)
    # Python and Dart must see the same inputs and compute the same network.
    gap = (chance - data['log_chance']).abs().max().item()
    if gap > 0.01:
        raise SystemExit(f'Python and Dart disagree on the chance of a move (by {gap:.3f})')
    advantage = torch.tensor(advantages(data['gain'].tolist(), data['last'].tolist(), value.tolist(), args.lam))
    target = advantage + value
    explained = 1 - (target - value).var().item() / max(target.var().item(), 1e-9)
    advantage = (advantage - advantage.mean()) / (advantage.std() + 1e-8)

    moved = entropy_sum = steps = 0
    stop = not train_actor
    for _ in range(args.epochs):
        for idx in torch.randperm(n).split(args.batch):
            x, legal = batch(data, idx)
            loss = (critic(x).squeeze(1) - target[idx]).square().mean()
            critic_opt.zero_grad()
            loss.backward()
            critic_opt.step()
            if stop:
                continue
            logs = log_chances(actor, x, legal)
            ratio_log = logs.gather(1, data['picked'][idx, None]).squeeze(1) - chance[idx]
            ratio = ratio_log.exp()
            adv = advantage[idx]
            gain = torch.min(ratio * adv, ratio.clamp(1 - args.clip, 1 + args.clip) * adv).mean()
            entropy = -(logs.exp() * logs.masked_fill(~legal, 0)).sum(1).mean()
            actor_opt.zero_grad()
            (-gain - entropy_weight * entropy).backward()
            torch.nn.utils.clip_grad_norm_(actor.parameters(), 0.5)
            actor_opt.step()
            change = (ratio - 1 - ratio_log).mean().item()  # estimate of the KL divergence
            moved, entropy_sum, steps = moved + change, entropy_sum + entropy.item(), steps + 1
            stop = change > args.max_change
    return explained, moved / max(steps, 1), entropy_sum / max(steps, 1)


def main():
    ap = argparse.ArgumentParser(formatter_class=argparse.ArgumentDefaultsHelpFormatter)
    ap.add_argument('--out', required=True, type=pathlib.Path)
    ap.add_argument('--start', default=str(HERE.parent / 'net-e2.json'), help='network to start from')
    ap.add_argument('--rounds', type=int, default=300)
    ap.add_argument('--games', type=int, default=2000, help='games per round')
    ap.add_argument('--check-every', type=int, default=10)
    ap.add_argument('--check-games', type=int, default=4000, help='games per opponent in a check')
    ap.add_argument('--critic-first', type=int, default=5, help='rounds that train only the critic')
    ap.add_argument('--lr', type=float, default=1e-4)
    ap.add_argument('--critic-lr', type=float, default=5e-4)
    ap.add_argument('--epochs', type=int, default=3)
    ap.add_argument('--batch', type=int, default=4096)
    ap.add_argument('--clip', type=float, default=0.2)
    ap.add_argument('--lam', type=float, default=0.95)
    ap.add_argument('--entropy', type=float, default=0.01, help='falls to a tenth over the run')
    ap.add_argument('--max-change', type=float, default=0.03, help='ends the round for the actor')
    ap.add_argument('--jobs', type=int, default=os.cpu_count())
    args = ap.parse_args()

    out = args.out
    games_dir = out / 'games'
    games_dir.mkdir(parents=True, exist_ok=True)
    log = open(out / 'log.txt', 'a', encoding='utf-8')

    def say(text):
        print(text, flush=True)
        log.write(text + '\n')
        log.flush()

    program = out / 'self_play'
    say('compiling the game program ...')
    subprocess.run([os.environ.get('DART', 'dart'), 'compile', 'exe', 'bin/self_play.dart', '-o', program.resolve()],
                   cwd=ENGINE, check=True, stdout=subprocess.DEVNULL)

    torch.manual_seed(1)
    actor = load_actor(args.start)
    critic = network([CRITIC_INPUTS, 512, 512, 1])
    actor_opt = torch.optim.Adam(actor.parameters(), lr=args.lr)
    critic_opt = torch.optim.Adam(critic.parameters(), lr=args.critic_lr)
    parts = {'actor': actor, 'critic': critic, 'actor_opt': actor_opt, 'critic_opt': critic_opt}
    first, best, spent = 1, 0.5, 0.0
    start = out / 'start.gnn'
    checkpoint = out / 'checkpoint.pt'
    if checkpoint.exists():
        state = torch.load(checkpoint)
        if state['start'] != args.start:
            raise SystemExit(f'{out} was started from {state["start"]}; use another --out')
        for name, part in parts.items():
            part.load_state_dict(state[name])
        first, best, spent = state['round'] + 1, state['best'], state['spent']
        say(f'going on after round {first - 1}')
    else:
        save_gnn(actor, start)
    current = out / 'current.gnn'
    save_gnn(actor, current)

    def check(round_no):
        """Best moves only, the same deals every time; returns the share won against the start."""
        results = {}
        for name in ('the start', 'careful'):
            other = start if name == 'the start' else name
            r = play(program, current, [other], args.check_games, 9_400_000, args.jobs)
            results[name] = r['wins'] / r['games']
        error = 196 * math.sqrt(0.25 / args.check_games)
        say(f'  CHECK after round {round_no}: wins ' + ', '.join(
            f'{100 * share:.1f}% vs {name}' for name, share in results.items()) + f' (each ±{error:.1f})')
        return results['the start']

    say(f'{args.rounds} rounds of {args.games} games, a check every {args.check_every}; Ctrl+C is safe')
    if first == 1:
        check(0)
    session = time.time()
    for round_no in range(first, args.rounds + 1):
        began = time.time()
        # Three games in four against itself, the others against older versions.
        older = [start, *sorted(out.glob('old-*.gnn'))]
        opponents = []
        for k in range(8):
            opponents += ['self'] * 3 + [older[(round_no * 8 + k * 5) % len(older)]]
        played = play(program, current, opponents, args.games, 10_000_000 + round_no * args.games, args.jobs, games_dir)
        data = read(games_dir, args.jobs)
        warming = round_no <= args.critic_first
        entropy_weight = args.entropy * (1 - 0.9 * round_no / args.rounds)
        explained, change, entropy = learn(data, actor, critic, actor_opt, critic_opt, args, not warming, entropy_weight)
        save_gnn(actor, current)

        checked = round_no % args.check_every == 0 or round_no == args.rounds
        took = time.time() - began
        spent += took
        left = (time.time() - session) / (round_no - first + 1) * (args.rounds - round_no)
        detail = 'critic only' if warming else f'change {change:.4f} · entropy {entropy:.3f}'
        say(f'round {round_no}/{args.rounds} · {played["decisions"]:,} decisions · games {played["seconds"]:.0f} s, '
            f'learning {took - played["seconds"]:.0f} s · critic explains {100 * explained:.0f}% · {detail} · '
            f'{duration(spent)} so far, about {duration(left)} left')
        if checked:
            share = check(round_no)
            save_json(actor, out / 'latest.json')
            if share > best:
                best = share
                save_json(actor, out / 'best.json')
                say(f'  best so far, saved to {out / "best.json"}')
        if round_no % 20 == 0:
            shutil.copy(current, out / f'old-{round_no:05d}.gnn')
        state = {name: part.state_dict() for name, part in parts.items()}
        state |= {'round': round_no, 'best': best, 'spent': spent, 'start': args.start}
        replace(checkpoint, lambda p: torch.save(state, p))
    say(f'done; best check {100 * best:.1f}% against the start')


if __name__ == '__main__':
    try:
        main()
    except KeyboardInterrupt:
        print('\nstopped; the same command goes on from the last finished round')
