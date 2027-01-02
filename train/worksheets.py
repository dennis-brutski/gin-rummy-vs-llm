"""Trains Qwen3.5 0.8B on the best bot's hands as texts and judges the moves it then writes.

    uv run worksheets.py --train worksheets.jsonl --choose worksheets-choose.jsonl --format worksheet --lr 1e-5 --seed 1 --out runs/ws/worksheet-1
    uv run worksheets.py --check    # tiny untrained model and made-up hands: does it run, on any PC?

Trains all weights, with the fastest settings that fit the RTX 3080 (docs/superpowers/specs/2027-01-02-reasoning-first-design.md).
Writes to --out: `weights.safetensors`, `run.json`, `judged-choose.jsonl` (the first games with 500 decisions, to choose
settings) and `judged.jsonl` (the others, for `compare_worksheets.py`). A worksheet run also writes `judged-helped.jsonl`:
the same decisions with the facts and the guess network's chances filled in, so that the model only judges and moves.
"""

import argparse
import json
import math
import os
import random
import sys
import tempfile
import time
import traceback

from gin_train.worksheet import CLUES, FACTS, FORMATS, LOWEST, SUITS, VOCAB, move_target, prompts, read_answer, read_hands, render, worsen
from train import commit, sha256

os.environ.setdefault('TRITON_DEFAULT_FP_FUSION', '1')  # as train.py

BASE = 'Qwen/Qwen3.5-0.8B'
BUDGET = 4000  # tokens of a step, counted as worksheets in letters whatever the format: every run gets the same steps
TABLE_LR = 3e-4
WARM_UP = 0.03
CHOOSE = 500
WORSE = 300  # decisions whose facts are made worse
TOGETHER = 64  # answers written at once
SPREAD = 3  # tenths of a point: about the error of a value from 960 deals
CARDS = set(VOCAB[:52])


class Words:
    """Words as rows of the model's small table: one row each (`own`), or the base model's tokens (`letters`)."""

    def __init__(self, mode, tokenizer):
        self.mode = mode
        self._ids = lambda s: tokenizer(s, add_special_tokens=False)['input_ids']
        if mode == 'own':
            self.names = list(VOCAB)
            self.pieces = [self._ids(w) for w in VOCAB]  # a row starts as the mean of these
            self._rows = {(w, first): (i,) for i, w in enumerate(VOCAB) for first in (True, False)}
        else:
            ids = {(w, first): self._ids(w if first or w == '\n' else ' ' + w) for w in VOCAB for first in (True, False)}
            tokens = sorted({t for of in ids.values() for t in of})
            self.names = [tokenizer.decode([t]) for t in tokens]
            self.pieces = [[t] for t in tokens]
            place = {t: i for i, t in enumerate(tokens)}
            self._rows = {k: tuple(place[t] for t in of) for k, of in ids.items()}
        (self.end,) = self._rows['\n', False]
        self.heads = [self._rows[w, True] for w in ('meld', 'holds', 'ready')]
        self.cards = {self._rows[w, True] for w in CARDS}
        self.clues = [self._rows[w, False] for w in (*CLUES, 'none')]
        # With a row per number a value is learned with its neighbours, and written as the average of what is likely.
        self.values = {self._rows[str(n), False][0]: n for n in range(LOWEST, 1)} if mode == 'own' else {}
        self.numbers = {self._rows[w, False][0] for w in VOCAB if w.lstrip('-').isdigit()}

    def word(self, word, first):
        return self._rows[word, first]

    def near(self, value):
        """The rows of the values around `value` and their probabilities, which average to `value`."""
        reach = min(-value, value - LOWEST, 3 * SPREAD)
        shares = {value + d: math.exp(-d * d / (2 * SPREAD * SPREAD)) for d in range(-reach, reach + 1)}
        return [(self._rows[str(n), False][0], p / sum(shares.values())) for n, p in shares.items()]

    def encode(self, words):
        rows, first = [], True
        for word in words:
            rows += self._rows[word, first]
            first = word == '\n'
        return rows

    def decode(self, rows):
        if self.mode == 'own':
            return [self.names[r] for r in rows]
        *lines, rest = ''.join(self.names[r] for r in rows).split('\n')
        return [w for line in lines for w in [*line.split(), '\n']] + rest.split()

    def allowed(self, line, moves, fmt):
        """The rows that may follow the unfinished `line`, None for any: a line that is no card fact starts with a legal
        move, so that only a legal move can be written. In a worksheet clues may follow the card of a move."""
        if any(line[: len(h)] == h for h in self.heads):
            return None
        if any(line[: len(m)] == m and line[len(m) : len(m) + 1] and line[len(m)] in self.numbers for m in moves):
            return None
        starts = list(moves)
        if fmt == 'worksheet':
            clues = [m + c for m in moves if m in self.cards for c in self.clues]
            if any(line[: len(c)] == c for c in clues):
                return None
            starts += self.heads + clues
        options = {s[len(line)] for s in starts if s[: len(line)] == line and len(s) > len(line)}
        if line in moves:
            options |= {self.end} | (self.numbers if fmt != 'move' else set())
        return options


def example(hand, fmt, rng, temperature, words, hide=0.0):
    """(rows, what to learn as (place, row, probability)) of one hand, with suits swapped by `rng`.

    `hide` is the chance that the cards are left out, so that the values can only come from the facts.
    """
    hidden = rng.random() < hide
    suits = ''.join(rng.sample(SUITS, 4))
    swap = dict(zip(SUITS, suits))
    sheets = iter([s['sheet'] for s in hand['steps'] if 'sheet' in s])
    rows, learn = [], []
    for piece in render(hand, fmt, rng, suits, hidden):
        new = words.encode(piece.words)
        soft = 0
        if piece.kind == 'move':
            target = move_target(next(sheets), temperature)
            if fmt == 'move':
                target = {words.word(w[0] + swap[w[1]] if w in CARDS else w, True): p for w, p in target.items()}
                soft = len(words.word(piece.words[0], True))
                for k in range(soft):  # each token of the word, given those before it
                    fits = {t: p for t, p in target.items() if t[:k] == tuple(new[:k])}
                    learn += [(len(rows) + k, t[k], p / sum(fits.values())) for t, p in fits.items()]
        if piece.kind != 'given':
            learn += [(len(rows) + k, new[k], 1.0) for k in range(soft, len(new))]
        if piece.kind == 'value' and words.values:
            learn.remove((len(rows) + len(new) - 2, new[-2], 1.0))
            learn += [(len(rows) + len(new) - 2, row, p) for row, p in words.near(int(piece.words[-2]))]
        rows += new
    return rows, learn


def steps_of(lengths, passes, seed):
    """For every step of the training the hands in it, as (pass, place of the hand)."""
    steps = []
    for n in range(passes):
        rng = random.Random(f'{seed}-{n}')
        order = list(range(len(lengths)))
        rng.shuffle(order)
        made = []
        for start in range(0, len(order), 64):
            now = []
            for i in sorted(order[start : start + 64], key=lengths.__getitem__):
                if now and lengths[i] * (len(now) + 1) > BUDGET:
                    made.append(now)
                    now = []
                now.append((n, i))
            made.append(now)
        rng.shuffle(made)
        steps += made
    return steps


class ExactAdamW:
    """AdamW for 16-bit weights that keeps what rounding cuts off in `rest` and adds it the next time.

    Plain 16-bit weights round most steps of this size away.
    """

    def __init__(self, weights, betas=(0.9, 0.98), eps=1e-8):
        import torch

        self.betas, self.eps, self.steps = betas, eps, 0
        self.state = [(p, *(torch.zeros_like(p) for _ in range(3))) for p in weights]

    def step(self, lr):
        import torch

        self.steps += 1
        b1, b2 = self.betas
        with torch.no_grad():
            for p, mean, square, rest in self.state:
                g = p.grad.float()
                m = mean.to(torch.float32, copy=True).lerp_(g, 1 - b1)
                v = square.to(torch.float32, copy=True).mul_(b2).addcmul_(g, g, value=1 - b2)
                mean.copy_(m)
                square.copy_(v)
                v.div_(1 - b2**self.steps).sqrt_().add_(self.eps)
                exact = p.to(torch.float32, copy=True).add_(rest).addcdiv_(m, v, value=-lr / (1 - b1**self.steps))
                p.copy_(exact)
                rest.copy_(exact.sub_(p))
                p.grad = None


def first_heavy(pieces):
    """The average of a word's pieces, the first ones counting more: else 12 and 21 would start as the same word."""
    import torch

    weights = torch.arange(len(pieces), 0, -1.0)
    return (weights[:, None] * pieces).sum(0) / weights.sum()


class Model:
    """The layers of Qwen3.5 with a small table of `words` instead of its own, which also gives the output."""

    def __init__(self, mode, device, tiny=False):
        import torch
        from transformers import AutoConfig, AutoModelForCausalLM, AutoTokenizer

        self.tokenizer = AutoTokenizer.from_pretrained(BASE)
        self.words, self.device = Words(mode, self.tokenizer), device
        if tiny:
            config = AutoConfig.from_pretrained(BASE)
            config = getattr(config, 'text_config', config)
            config.num_hidden_layers, config.layer_types = 4, config.layer_types[:4]
            base = AutoModelForCausalLM.from_config(config, dtype=torch.bfloat16)
        else:
            base = AutoModelForCausalLM.from_pretrained(BASE, dtype=torch.bfloat16)
        known = base.get_input_embeddings().weight.detach().float()
        self.table = torch.nn.Parameter(torch.stack([first_heavy(known[p]) for p in self.words.pieces]).to(device))
        self.body = base.model
        self.body.embed_tokens = None  # the large table can stay off the card
        self.body.to(device)
        base.activation_checkpointing_enable(every_n_layers=1)

    def hidden(self, rows, **kwargs):
        dtype = next(self.body.parameters()).dtype
        return self.body(inputs_embeds=self.table[rows].to(dtype), **kwargs)

    def loss(self, batch):
        """The mean over all words to learn. Filled up on the right, which needs no mask: nothing looks ahead."""
        import torch

        width = max(len(rows) for rows, _ in batch)
        rows = torch.tensor([r + [0] * (width - len(r)) for r, _ in batch], device=self.device)
        places = {}  # the place before a word predicts it
        learn = [(places.setdefault((b, at - 1), len(places)), row, p) for b, (_, of) in enumerate(batch) for at, row, p in of]
        at = torch.tensor(list(places), device=self.device)
        hidden = self.hidden(rows, use_cache=False).last_hidden_state[at[:, 0], at[:, 1]]
        logp = (hidden.float() @ self.table.T).log_softmax(-1)
        which, row, p = zip(*learn)
        which, row = (torch.tensor(x, device=self.device) for x in (which, row))
        return -(logp[which, row] * torch.tensor(p, device=self.device)).sum() / len(places)

    def write(self, asked, fmt, limit, tell=None):
        """The rows the model writes after each of `asked`, (rows, legal moves as rows), always its likeliest one,
        but for a value the average of the likely ones."""
        import torch

        answers = [None] * len(asked)
        order = sorted(range(len(asked)), key=lambda i: len(asked[i][0]))
        self.body.eval()
        with torch.inference_mode():
            for start in range(0, len(order), TOGETHER):
                now = order[start : start + TOGETHER]
                for i, answer in zip(now, self._write([asked[i] for i in now], fmt, limit)):
                    answers[i] = answer
                if tell:
                    tell(start + len(now), len(order))
        return answers

    def _write(self, asked, fmt, limit):
        import torch

        # Read one by one, because this model's running state would also take in words that only fill up.
        read = [self.hidden(torch.tensor([rows], device=self.device), use_cache=True) for rows, _ in asked]
        hidden = torch.cat([r.last_hidden_state[:, -1] for r in read])
        lengths = [len(rows) for rows, _ in asked]
        cache = joined([r.cache for r in read], lengths)
        longest = max(lengths)
        seen = torch.tensor([[False] * (longest - n) + [True] * n for n in lengths], device=self.device)
        place = torch.tensor(lengths, device=self.device)[:, None]
        answers, lines, open_ = [[] for _ in asked], [()] * len(asked), set(range(len(asked)))
        for _ in range(limit):
            barred = torch.zeros(len(asked), len(self.words.names), dtype=torch.bool)
            for i in open_:
                options = self.words.allowed(lines[i], asked[i][1], fmt)
                if options is not None:
                    barred[i] = True
                    barred[i, list(options)] = False
            logits = (hidden.float() @ self.table.T).masked_fill(barred.to(self.device), -math.inf)
            picked = logits.argmax(-1).tolist()
            for i in list(open_):
                if picked[i] in self.words.values and lines[i] in asked[i][1]:
                    picked[i] = self.average(logits[i])
                answers[i].append(picked[i])
                if picked[i] != self.words.end:
                    lines[i] += (picked[i],)
                    continue
                if lines[i] in asked[i][1]:
                    open_.remove(i)
                lines[i] = ()
            if not open_:
                break
            seen = torch.cat([seen, seen.new_ones(len(asked), 1)], 1)
            hidden = self.hidden(
                torch.tensor(picked, device=self.device)[:, None], use_cache=True, cache=cache, position_ids=place,
                attention_mask={'full_attention': seen[:, None, None], 'linear_attention': None},
            ).last_hidden_state[:, -1]
            place = place + 1
        return answers

    def average(self, logits):
        """The row of the average value by `logits`."""
        rows, numbers = zip(*self.words.values.items())
        shares = logits[list(rows)].double().softmax(-1).tolist()
        return rows[numbers.index(round(sum(n * p for n, p in zip(numbers, shares))))]

    def save(self, path):
        from safetensors.torch import save_file

        save_file({'table': self.table.detach(), **{f'body.{k}': v for k, v in self.body.state_dict().items()}}, path)

    def read(self, path):
        import torch
        from safetensors.torch import load_file

        weights = load_file(path, device=self.device)
        with torch.no_grad():
            self.table.copy_(weights.pop('table'))
        self.body.load_state_dict({k.removeprefix('body.'): v for k, v in weights.items()})


def joined(caches, lengths):
    """One cache for all texts; the attention's part is filled up on the left, which its mask then hides."""
    import torch
    import torch.nn.functional as F

    longest, out = max(lengths), caches[0]
    for i, layer in enumerate(out.layers):
        layers = [c.layers[i] for c in caches]
        if hasattr(layer, 'recurrent_states'):
            layer.conv_states[0] = torch.cat([x.conv_states[0] for x in layers])
            layer.recurrent_states[0] = torch.cat([x.recurrent_states[0] for x in layers])
        else:
            for name in ('keys', 'values'):
                setattr(layer, name, torch.cat([F.pad(getattr(x, name), (0, 0, longest - n, 0)) for x, n in zip(layers, lengths)]))
    return out


def faster_kernels():
    """The settings of the second speed test that need an NVIDIA card."""
    import torch
    from fla.modules.causal_conv1d import causal_conv1d
    from transformers.models.qwen3_5 import modeling_qwen3_5 as qwen

    def conv(hidden_states, weight, bias=None, activation=None, **_):
        return causal_conv1d(hidden_states.transpose(1, 2), weight, bias, activation=activation)[0].transpose(1, 2)

    x, w = torch.randn(2, 16, 70, device='cuda'), torch.randn(16, 4, device='cuda')
    want = qwen.causal_conv1d_fn(x, w, activation='silu')
    assert torch.allclose(conv(x, w, activation='silu'), want, atol=1e-4), 'the convolution gives another result'
    qwen.causal_conv1d_fn = conv
    plain = qwen.torch_chunk_gated_delta_rule
    qwen.torch_chunk_gated_delta_rule = lambda *a, **k: plain(*a, disable_recompute=True, **k)


def clock(seconds):
    return f'{int(seconds) // 3600}:{int(seconds) // 60 % 60:02d}:{int(seconds) % 60:02d}'


def progress(what, every=20):
    """A function (done, of, more='') that prints now and then how far `what` is and when it ends."""
    started, last = time.monotonic(), [-math.inf]

    def tell(done, of, more=''):
        now = time.monotonic()
        if now - last[0] >= every or done == of:
            last[0] = now
            print(f'{what} {done}/{of}, {clock(now - started)} so far, about {clock((now - started) / done * (of - done))} left{more}', flush=True)

    return tell


def train(model, hands, args):
    """Trains `model` and returns what run.json says about it."""
    import torch

    letters = Words('letters', model.tokenizer)
    lengths = [len(letters.encode([w for p in render(h, 'worksheet', random.Random(0)) for w in p.words])) for h in hands]
    steps = steps_of(lengths, args.passes, args.seed)
    real = [sum('sheet' in s for s in h['steps']) for h in hands]
    optimizer = ExactAdamW([p for p in model.body.parameters() if p.requires_grad])
    table = torch.optim.AdamW([model.table], lr=TABLE_LR, betas=(0.9, 0.98), weight_decay=0)
    warm_up = max(1, round(WARM_UP * len(steps)))
    model.body.train()
    losses, decisions, tokens, started, tell = [], 0, 0, time.monotonic(), progress('training, step')
    for n, step in enumerate(steps, start=1):
        batch = [
            example(hands[i], args.format, random.Random(f'{args.seed}-{of}-{i}'), args.temperature, model.words, args.hide)
            for of, i in step
        ]
        share = min(n / warm_up, 0.5 + 0.5 * math.cos(math.pi * max(0, n - warm_up) / max(1, len(steps) - warm_up)))
        loss = model.loss(batch)
        loss.backward()
        optimizer.step(args.lr * share)
        table.param_groups[0]['lr'] = TABLE_LR * share
        table.step()
        table.zero_grad()
        losses.append(loss.item())
        if not math.isfinite(losses[-1]):
            raise ValueError(f'the loss of step {n} is {losses[-1]}')
        decisions += sum(real[i] for _, i in step)
        tokens += sum(len(rows) for rows, _ in batch)
        seconds = time.monotonic() - started
        recent = losses[-20:]
        tell(n, len(steps), f', loss {sum(recent) / len(recent):.3f}, {decisions / seconds:.0f} decisions/s')
    tenth = max(1, len(losses) // 10)
    return dict(
        steps=len(steps), seconds=seconds, decisions_per_second=decisions / seconds, tokens_per_second=tokens / seconds,
        losses=[sum(x) / len(x) for x in (losses[i : i + tenth] for i in range(0, len(losses), tenth))],
        memory_gb=torch.cuda.max_memory_reserved() / 1e9 if model.device == 'cuda' else 0.0,
    )


def longest_answer(hands, fmt, words):
    longest = now = 0
    for hand in hands:
        for piece in render(hand, fmt, random.Random(0)):
            now = 0 if piece.kind == 'given' else now + len(words.encode(piece.words))
            if piece.kind == 'move':
                longest = max(longest, now)
    return longest


def kind_of(moves):
    first = {m[0] for m in moves}
    return 'draw' if first & {'take', 'stock', 'pass'} else 'knock' if 'knock' in first else 'discard'


def mean(numbers):
    return sum(numbers) / len(numbers) if numbers else None


def judge(model, hands, args):
    """(decisions to choose settings with, the others, what run.json says) for the judged decisions of `hands`."""
    words, fmt = model.words, args.format
    of = []
    for hand in hands:
        for place, asked in prompts(hand, fmt, random.Random(f'{hand["seed"]}-{hand["hand"]}-{hand["seat"]}')):
            sheet = hand['steps'][place]['sheet']
            moves = {tuple(words.encode(m)) for m in sheet['judge']['moves']}
            of.append((hand, place, sheet, asked, moves))
    limit = round(1.5 * longest_answer(hands, fmt, words)) + 2
    written = model.write([(words.encode(asked), moves) for *_, asked, moves in of], fmt, limit, progress('judging, decision'))
    written = [words.decode(rows) for rows in written]
    answers = [read_answer(w, sheet, fmt) for w, (_, _, sheet, _, _) in zip(written, of)]

    name = fmt + (f' {args.words}' if args.words != 'own' else '') + (f' hide {args.hide:g}' if args.hide else '')
    first, rest = judged_lines(of, answers, name, args)
    facts = sum(a.lines for a in answers)
    found = dict(
        decisions_choose=len(first), lost_choose=mean([x['lost'] for x in first]),
        decisions=len(rest), lost=mean([x['lost'] for x in rest]),
        lost_by_kind={k: mean([x['lost'] for x in rest if x['kind'] == k]) for k in ('draw', 'discard', 'knock')},
        # Of the answers with values, how often the move is one with the highest value.
        follows=mean([a.values.get(' '.join(a.move)) == max(a.values.values()) for a in answers if a.move and a.values]),
        no_legal_move=sum(a.move is None for a in answers),
        true_lines=sum(a.true_lines for a in answers) / facts if facts else None,
        true_clues=sum(a.true_clues for a in answers) / max(1, sum(a.clues for a in answers)) if fmt == 'worksheet' else None,
        opponent=against_truth([(a, sheet) for a, (_, _, sheet, _, _) in zip(answers, of)]),
        won_off=mean([
            abs(f[0] - sheet['judge']['forecasts'][sheet['judge']['moves'].index(m.split())][0])
            for a, (_, _, sheet, _, _) in zip(answers, of) for m, f in a.forecasts.items()
        ]),
        samples=[{'wrote': ' '.join(w), 'lost': a.lost} for w, a in zip(written[:10], answers)],
    )
    if fmt == 'worksheet':
        found['worse_facts'] = worse_facts(model, list(zip(of, written, answers)), limit)
        asked = [(words.encode(p), moves) for p, (*_, moves) in zip(prompts_of(hands, fmt, helped=True), of)]
        helped = [read_answer(words.decode(rows), sheet, fmt) for rows, (_, _, sheet, _, _) in zip(
            model.write(asked, fmt, limit, progress('judging with help, decision')), of)]
        _, found['helped'] = judged_lines(of, helped, f'{name} helped', args)
        found['lost_helped'] = mean([x['lost'] for x in found['helped']])
    return first, rest, found


def prompts_of(hands, fmt, helped=False):
    """The words before each judged decision of `hands`, always with the same order of the candidates."""
    return [asked for h in hands for _, asked in prompts(h, fmt, random.Random(f'{h["seed"]}-{h["hand"]}-{h["seat"]}'), helped)]


def judged_lines(of, answers, name, args):
    """The lines of the decisions to choose settings with, and of the others."""
    lines, choosing, last = [], True, None
    for (hand, place, sheet, _, _), a in zip(of, answers):
        if hand['seed'] != last:  # never splits a game
            choosing, last = choosing and len(lines) < args.choose_first, hand['seed']
        lines.append((choosing, {
            'run': name, 'run_seed': args.seed, 'seed': hand['seed'],
            'hand': hand['hand'], 'seat': hand['seat'], 'step': place, 'kind': kind_of(sheet['judge']['moves']), 'lost': a.lost,
        }))
    return [line for chosen, line in lines if chosen], [line for chosen, line in lines if not chosen]


def against_truth(judged):
    """The written chances against the opponent's real cards, in steps of 10%: how many, their mean, the share that was true."""
    steps = {}
    for answer, sheet in judged:
        really = sheet['really']
        for name, chance in answer.chances.items():
            if name != 'ready' and name not in [line[0] for line in sheet['judge']['opponent']]:
                continue  # no card of this hand that it may throw
            true = really['ready'] if name == 'ready' else name in really['uses']
            steps.setdefault(('ready' if name == 'ready' else 'card', min(9, chance // 10)), []).append((chance, true))
    return [
        {'what': what, 'from': 10 * step, 'count': len(of), 'written': mean([c for c, _ in of]), 'true': 100 * mean([t for _, t in of])}
        for (what, step), of in sorted(steps.items())
    ]


def worse_facts(model, judged, limit):
    """How often a candidate's value falls against the other's after one of its facts was made worse."""
    words, asked, about = model.words, [], []
    for (_, _, sheet, prompt, moves), written, answer in judged[-WORSE:]:
        ranked = sorted(answer.values, key=lambda m: (answer.move is None or m != ' '.join(answer.move), -answer.values[m]))
        if len(ranked) < 2:
            continue
        favourite, second = ranked[:2]
        for move, other, which in ((favourite, second, 'favourite'), (second, favourite, 'second')):
            for fact in (*FACTS, 'chance'):
                if fact == 'chance' and (move.startswith('knock') or move.split()[-1] == other.split()[-1]):
                    continue  # after a knock the opponent can't take it, and both moves would change
                try:
                    worse = worsen(written, move.split(), fact)
                except ValueError:  # it wrote no proper fact line of this move
                    continue
                if worse == written[: len(worse)]:  # already as bad as can be
                    continue
                asked.append((words.encode(prompt + worse), moves))
                about.append((sheet, worse, move, other, which, fact, answer.values[move] - answer.values[other]))
    counts = {}
    if not asked:
        return counts
    for rows, (sheet, worse, move, other, which, fact, before) in zip(
        model.write(asked, 'worksheet', limit, progress('worse facts, answer')), about
    ):
        values = read_answer(worse + words.decode(rows), sheet, 'worksheet').values
        fell = move in values and other in values and values[move] - values[other] < before
        for key in ('all', which, fact):
            tried = counts.setdefault(key, {'tried': 0, 'fell': 0})
            tried['tried'] += 1
            tried['fell'] += fell
    return counts


def run(args, tiny=False):
    import torch

    train_hands, choose_hands = read_hands(args.train, 'train'), read_hands(args.choose, 'choose')
    if not train_hands or not any('judge' in s.get('sheet', {}) for h in choose_hands for s in h['steps']):
        raise ValueError('no hands to train on, or no judged decisions')
    gpu = torch.cuda.is_available()
    if not gpu and not tiny:
        raise ValueError('no graphics card found')
    if gpu:
        torch.cuda.set_per_process_memory_fraction(0.92)  # stop instead of borrowing the PC's memory
        faster_kernels()
    torch.manual_seed(args.seed)
    model = Model(args.words, 'cuda' if gpu else 'cpu', tiny)
    os.makedirs(args.out, exist_ok=True)
    record = dict(
        arguments=vars(args), sha256={'train': sha256(args.train), 'choose': sha256(args.choose)}, commit=commit(),
        train_decisions=sum('sheet' in s for h in train_hands for s in h['steps']),
    )
    record['training'] = train(model, train_hands, args)
    model.save(os.path.join(args.out, 'weights.safetensors'))
    if gpu:
        torch.cuda.empty_cache()
    first, rest, record['judged'] = judge(model, choose_hands, args)
    helped = record['judged'].pop('helped', None)
    for name, lines in (('judged-choose.jsonl', first), ('judged.jsonl', rest), ('judged-helped.jsonl', helped)):
        if lines is None:
            continue
        with open(os.path.join(args.out, name), 'w', encoding='utf-8') as f:
            f.writelines(json.dumps(line) + '\n' for line in lines)
    with open(os.path.join(args.out, 'run.json'), 'w', encoding='utf-8') as f:
        json.dump(record, f, indent=1)
    return model, record


def report(record):
    t, j = record['training'], record['judged']
    print(f'\ntrained in {clock(t["seconds"])}, {t["decisions_per_second"]:.0f} decisions/s, {t["memory_gb"]:.1f} GB')
    for name, count, lost in (('to choose settings', 'decisions_choose', 'lost_choose'), ('for the result', 'decisions', 'lost')):
        if j[count]:
            print(f'{name}: loses {j[lost]:.2f} points a decision over {j[count]} decisions')
    if j.get('lost_helped') is not None:
        print(f'with facts and the guess network filled in: loses {j["lost_helped"]:.2f} points')
    print(f'no legal move: {j["no_legal_move"]}')
    if j['follows'] is not None:
        print(f'move has the highest value it wrote: {j["follows"]:.1%}')
    if j['true_lines'] is not None:
        print(f'fact lines completely true: {j["true_lines"]:.1%}')
    if j['true_clues'] is not None:
        print(f'clues about the opponent completely true: {j["true_clues"]:.1%}')
    for o in j['opponent']:
        what = 'it can use the card' if o['what'] == 'card' else 'it can knock soon'
        print(f'{what}: wrote {o["written"]:.0f}% on average, true in {o["true"]:.0f}% of {o["count"]}')
    if j['won_off'] is not None:
        print(f'forecast share won: off by {j["won_off"]:.1f} points on average')
    for key, c in j.get('worse_facts', {}).items():
        print(f'value falls with a worse fact, {key}: {c["fell"] / c["tried"]:.0%} of {c["tried"]}')


LIMIT = 0.01  # of an output's length


def check_one(fmt, mode, hide):
    """One format with a tiny untrained model and the hands of the tests."""
    import torch

    from tests.worksheet_test import every_word, judged

    torch.set_num_threads(2)  # four of these run at once
    hands = [judged(), every_word()]
    with tempfile.TemporaryDirectory() as folder:
        paths = {}
        for use, seed in (('train', 7_000_000), ('choose', 9_300_000)):
            paths[use] = os.path.join(folder, f'{use}.jsonl')
            with open(paths[use], 'w', encoding='utf-8') as f:
                f.writelines(json.dumps({**h, 'seed': seed + i}) + '\n' for i, h in enumerate(hands))
        args = parse(['--train', paths['train'], '--choose', paths['choose'], '--format', fmt, '--words', mode, '--lr', '1e-4',
                      '--passes', '12', '--hide', str(hide), '--out', os.path.join(folder, 'run')])
        args.choose_first = 1
        model, record = run(args, tiny=True)
        losses = record['training']['losses']
        assert losses[-1] < 0.8 * losses[0], f'the loss does not fall: {losses}'
        assert record['judged']['decisions'] and record['judged']['decisions_choose'], 'the decisions were not split'
        helped = os.path.join(args.out, 'judged-helped.jsonl')
        assert os.path.exists(helped) == (fmt == 'worksheet'), 'only a worksheet is judged with help'
        if fmt == 'move':
            assert record['judged']['no_legal_move'] == 0, 'an illegal move was written'

        # In 32 bits, where an untrained model has no ties.
        words = model.words
        asked = [(words.encode(p), {tuple(words.encode(m)) for m in h['steps'][at]['sheet']['judge']['moves']})
                 for h in hands for at, p in prompts(h, fmt, random.Random(1))]
        assert len({len(rows) for rows, _ in asked}) > 1, 'the prompts are equally long'
        model.body.float()
        # With the saved state the model must see the same as without it. Its outputs are compared, not its words: an
        # untrained model hides a fault there, and where two words are almost equal a graphics card may pick the other.
        plain, outputs = model.hidden, []

        def kept(*of, **how):
            out = plain(*of, **how)
            outputs.append(out.last_hidden_state[:, -1])
            return out

        model.hidden = kept
        runs = [(asked, model.write(asked, fmt, 60), outputs)]
        for a in asked:
            outputs = []
            runs.append(([a], model.write([a], fmt, 60), outputs))
        model.hidden = plain
        off = 0.0
        for of, answers, seen in runs:
            order = sorted(range(len(of)), key=lambda i: len(of[i][0]))
            for at, i in enumerate(order):
                (rows, moves), answer = of[i], answers[i]
                with torch.inference_mode():
                    want = plain(torch.tensor([rows + answer], device=model.device), use_cache=False).last_hidden_state[0]
                line = ()
                for k, row in enumerate(answer):
                    options = words.allowed(line, moves, fmt)
                    assert options is None or row in options, 'a word was written that is not allowed'
                    line = () if row == words.end else (*line, row)
                    have = seen[at][0] if k == 0 else seen[len(of) + k - 1][at]
                    off = max(off, ((have - want[len(rows) + k - 1]).norm() / want[len(rows) + k - 1].norm()).item())
        together = runs[0][1]
        assert off < LIMIT, f'the saved state is wrong: the outputs differ by {off:.2%}'
        again = Model(mode, model.device, tiny=True)
        again.read(os.path.join(args.out, 'weights.safetensors'))
        again.body.float()
        assert together == again.write(asked, fmt, 60), 'a saved run writes other answers'
    return off


def check():
    import concurrent.futures
    import multiprocessing

    parts = [('worksheet', 'own', 0), ('worksheet', 'letters', 0.5), ('move', 'letters', 0), ('values', 'own', 0)]
    with concurrent.futures.ProcessPoolExecutor(len(parts), multiprocessing.get_context('spawn')) as pool:
        failed = False
        for part, done in [(part, pool.submit(check_one, *part)) for part in parts]:
            try:
                print('passed:', *part, f'(outputs with a saved state differ by at most {done.result():.4%})', flush=True)
            except Exception as e:
                failed = True
                traceback.print_exception(e)
                print('FAILED:', *part, flush=True)
    if failed:
        sys.exit('Check failed.')
    print('Check passed. The speeds and losses above mean nothing: tiny untrained model, made-up hands.')


def parse(argv):
    parser = argparse.ArgumentParser(description='Train a model on hands as texts and judge its moves.')
    parser.add_argument('--train', required=True, help='hands of record_worksheets.dart, seeds of the training range')
    parser.add_argument('--choose', required=True, help='hands with judged decisions, seeds of the choose range')
    parser.add_argument('--format', choices=FORMATS, required=True)
    parser.add_argument('--lr', type=float, required=True, help='learning rate of the layers')
    parser.add_argument('--out', required=True)
    parser.add_argument('--seed', type=int, default=1)
    parser.add_argument('--words', choices=('own', 'letters'), default='own', help="one row per word, or the base model's tokens (own)")
    parser.add_argument('--passes', type=int, default=1, help='passes over the hands (1)')
    parser.add_argument('--hide', type=float, default=0, help='share of the worksheets trained without the cards, 0 to 1 (0)')
    parser.add_argument('--temperature', type=float, default=2, help='of the move targets, in points (2)')
    args = parser.parse_args(argv)
    if args.lr <= 0 or args.temperature <= 0 or args.passes < 1:
        parser.error('--lr and --temperature must be above 0, --passes at least 1')
    if not 0 <= args.hide <= 1 or args.hide and args.format != 'worksheet':
        parser.error('--hide must be 0 to 1, and is only for worksheets')
    args.choose_first = CHOOSE
    return args


def main(argv):
    if argv == ['--check']:
        check()
        return 0
    args = parse(argv)
    if os.path.exists(os.path.join(args.out, 'run.json')):
        print(f'{args.out} already holds a run', file=sys.stderr)
        return 2
    try:
        _, record = run(args)
    except (OSError, ValueError) as e:
        print(e, file=sys.stderr)
        return 2
    report(record)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
