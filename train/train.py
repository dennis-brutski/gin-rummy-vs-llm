"""Trains the model with LoRA on the Teacher's values and judges it on the positions for choosing.

    uv run train.py --train train-20k.prompted.jsonl --choose choose.prompted.jsonl --out runs/lr3e-4-t2

Writes to --out the adapter (`save_pretrained`, right after training, before judging) and
run.json: every argument, the SHA-256 of every file, the commit, positions per second, the
training loss at each tenth of the run and the results on the choosing positions. Prints the
same at the end.

Every --save-every optimizer steps it writes a checkpoint to <--out>/checkpoint/ (adapter/,
trainer.pt, state.json); the same command plus --resume goes on from there. The checkpoint is
removed once run.json is written.

Arguments, all files and the checkpoint's state.json are checked before torch is imported;
wrong ones exit 2.
"""

import argparse
import hashlib
import json
import math
import os
import pathlib
import random
import shutil
import subprocess
import sys
import time

from gin_train.data import (
    Position,
    decision_kind,
    micro_batches,
    read_positions,
    target,
    value_lost,
    value_lost_line,
)

# Keeps Triton's FP fusion on, as the runs so far used; a value the user set stays.
os.environ.setdefault('TRITON_DEFAULT_FP_FUSION', '1')

EVAL_BATCH = 8
CHECKPOINT = 'checkpoint'
# Arguments that may differ between a run and its resumption.
RESUME_FREE = ('resume', 'save_every')


def parse(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Trains the model with LoRA on the Teacher's values (letter probabilities)."
    )
    parser.add_argument('--train', required=True, nargs='+', help='one or more files of prompted training positions (.jsonl), seeds below 9,000,000')
    parser.add_argument('--choose', required=True, help='prompted positions for choosing (.jsonl), seeds 9,000,000–9,499,999')
    parser.add_argument('--out', required=True, help='directory for the adapter and run.json')
    parser.add_argument('--base', default='Qwen/Qwen3.5-0.8B', help='Hugging Face id or directory of the base model (Qwen/Qwen3.5-0.8B)')
    parser.add_argument('--lr', type=float, default=3e-4, help='peak learning rate (3e-4)')
    parser.add_argument('--temperature', type=float, default=2.0, help='target temperature in points (2)')
    parser.add_argument('--target', choices=('values', 'best'), default='values', help='softmax of the values, or all on the best (values)')
    parser.add_argument('--values', choices=('cautious', 'raw'), default='cautious', help='value − 2 × std error, or the raw value (cautious)')
    parser.add_argument('--rules', choices=('no', 'yes'), default='no', help='include the rules as system message (no)')
    parser.add_argument('--batch', type=int, default=32, help='positions per optimizer step (32)')
    parser.add_argument('--micro-batch', type=int, default=8, help='positions per forward and backward pass (8)')
    parser.add_argument('--rank', type=int, default=32, help='LoRA rank (32)')
    parser.add_argument('--alpha', type=float, default=32, help='LoRA alpha (32)')
    parser.add_argument('--epochs', type=int, default=1, help='passes over the training positions (1)')
    parser.add_argument('--warmup', type=float, default=0.03, help='warm-up as a share of the steps (0.03)')
    parser.add_argument('--limit', type=int, help='keep the first N training positions after the shuffle')
    parser.add_argument('--seed', type=int, default=1, help='seed of the shuffle and the LoRA weights (1)')
    parser.add_argument('--save-every', type=int, default=200, help='optimizer steps between checkpoints in <--out>/checkpoint/ (200)')
    parser.add_argument('--resume', action='store_true', help='go on from <--out>/checkpoint/; the other arguments must be those of the run')
    args = parser.parse_args(argv)
    for name in ('lr', 'temperature', 'alpha'):
        if not getattr(args, name) > 0:
            parser.error(f'--{name} must be above 0')
    for name in ('batch', 'micro_batch', 'rank', 'epochs', 'save_every'):
        if getattr(args, name) < 1:
            parser.error(f'--{name.replace("_", "-")} must be at least 1')
    if args.batch % args.micro_batch != 0:
        parser.error('--batch must be a multiple of --micro-batch')
    if not 0 <= args.warmup < 1:
        parser.error('--warmup must be from 0 up to below 1')
    if args.limit is not None and args.limit < 1:
        parser.error('--limit must be at least 1')
    return args


def sha256(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def commit() -> str | None:
    """`git rev-parse HEAD` of the checkout holding this script, None outside one."""
    try:
        result = subprocess.run(
            ['git', 'rev-parse', 'HEAD'],
            cwd=pathlib.Path(__file__).resolve().parent,
            capture_output=True,
            text=True,
        )
    except OSError:
        return None
    return result.stdout.strip() if result.returncode == 0 else None


def tenths(losses: list[float]) -> list[dict]:
    """The mean training loss over each tenth of the steps (fewer entries with fewer steps)."""
    marks = sorted({math.ceil(len(losses) * k / 10) for k in range(1, 11)} - {0})
    out, start = [], 0
    for end in marks:
        chunk = losses[start:end]
        out.append({'step': end, 'loss': sum(chunk) / len(chunk)})
        start = end
    return out


def option(name: str) -> str:
    return '--' + name.replace('_', '-')


def resume_mismatch(state: dict, arguments: dict, digests: dict) -> list[str]:
    """What keeps a checkpoint's state.json from going on with this call, one line each."""
    out = []
    saved = state.get('arguments', {})
    for name in sorted(set(saved) | set(arguments)):
        if name in RESUME_FREE or saved.get(name) == arguments.get(name):
            continue
        out.append(f'{option(name)}: the checkpoint has {saved.get(name)!r}, this call {arguments.get(name)!r}')
    for name, digest in digests.items():
        if state.get('sha256', {}).get(name) != digest:
            out.append(f'{option(name)}: the file differs from the one the checkpoint was trained on (SHA-256)')
    return out


def read_checkpoint_state(out: str, arguments: dict, digests: dict) -> dict | None:
    """The checkpoint's state.json when it fits this call; prints why and returns None otherwise."""
    path = os.path.join(out, CHECKPOINT, 'state.json')
    try:
        with open(path, encoding='utf-8') as f:
            state = json.load(f)
    except FileNotFoundError:
        print(f'{path}: no checkpoint to resume from', file=sys.stderr)
        return None
    except (OSError, ValueError) as e:
        print(f'{path}: cannot read the checkpoint: {e}', file=sys.stderr)
        return None
    mismatch = resume_mismatch(state, arguments, digests)
    if mismatch:
        print(f'{path}: the checkpoint was saved by another run:', file=sys.stderr)
        for line in mismatch:
            print(f'  {line}', file=sys.stderr)
        return None
    return state


def replace_dir(tmp: str, final: str) -> None:
    """Puts the complete `tmp` in place of `final`; `final` stays until `tmp` is complete."""
    old = final + '.old'
    shutil.rmtree(old, ignore_errors=True)
    if os.path.exists(final):
        os.rename(final, old)
    os.rename(tmp, final)
    shutil.rmtree(old, ignore_errors=True)


def main(argv: list[str]) -> int:
    args = parse(argv)
    try:
        train_files = [(path, read_positions(path, 'train')) for path in args.train]
        choose = read_positions(args.choose, 'choose')
    except (OSError, ValueError) as e:
        print(e, file=sys.stderr)
        return 2
    for path, positions in (*train_files, (args.choose, choose)):
        if not positions:
            print(f'{path}: no positions', file=sys.stderr)
            return 2
    train = [p for _, positions in train_files for p in positions]
    digests = {'train': [sha256(path) for path in args.train], 'choose': sha256(args.choose)}
    checkpoint_dir = os.path.join(args.out, CHECKPOINT)
    state = None
    if args.resume:
        state = read_checkpoint_state(args.out, vars(args), digests)
        if state is None:
            return 2
    elif os.path.exists(checkpoint_dir):
        print(
            f'{checkpoint_dir}: a checkpoint of an unfinished run is here; '
            'pass --resume to go on with it, or pick another --out',
            file=sys.stderr,
        )
        return 2
    # A game's positions sit next to each other in the files.
    rng = random.Random(args.seed)
    rng.shuffle(train)
    if args.limit is not None:
        train = train[: args.limit]
    os.makedirs(args.out, exist_ok=True)
    record = {
        'arguments': vars(args),
        'sha256': digests,
        'commit': commit(),
        'train_positions': len(train),
        'choose_positions': len(choose),
    }

    import torch

    from gin_train.model import letter_log_probs, load, prompt_ids

    torch.manual_seed(args.seed)
    with_rules = args.rules == 'yes'

    def targets(chunk: list[Position]) -> list[list[float]]:
        return [
            target(p, temperature=args.temperature, kind=args.target, values=args.values)
            for p in chunk
        ]

    def tokenized(chunk: list[Position]) -> list[list[int]]:
        return [prompt_ids(tokenizer, p, with_rules) for p in chunk]

    def batch_log_probs(chunk: list[Position], prompts: list[list[int]]):
        return letter_log_probs(model, prompts, [len(p.letters) for p in chunk])

    def losses(log_probs, wanted: list[list[float]]):
        return [
            -(torch.tensor(t, device=lp.device) * lp).sum() for lp, t in zip(log_probs, wanted)
        ]

    model, tokenizer = load(args.base, None)
    # Recomputes activations in the backward pass instead of keeping them: fits a 10 GB card.
    model.activation_checkpointing_enable()
    model.enable_input_require_grads()
    from peft import LoraConfig, get_peft_model
    from transformers import get_cosine_schedule_with_warmup

    model = get_peft_model(
        model,
        LoraConfig(
            r=args.rank,
            lora_alpha=args.alpha,
            lora_dropout=0.0,
            target_modules='all-linear',
            task_type='CAUSAL_LM',
        ),
    )
    if state is not None:
        from peft.utils import load_peft_weights, set_peft_model_state_dict

        set_peft_model_state_dict(model, load_peft_weights(os.path.join(checkpoint_dir, 'adapter')))
    model.train()
    steps_per_epoch = math.ceil(len(train) / args.batch)
    steps = steps_per_epoch * args.epochs
    optimizer = torch.optim.AdamW([w for w in model.parameters() if w.requires_grad], lr=args.lr)
    scheduler = get_cosine_schedule_with_warmup(optimizer, round(args.warmup * steps), steps)

    step_losses: list[float] = []
    seconds_before = 0.0
    first_epoch, order = 0, None
    if state is not None:
        trainer = torch.load(os.path.join(checkpoint_dir, 'trainer.pt'), weights_only=False)
        optimizer.load_state_dict(trainer['optimizer'])
        scheduler.load_state_dict(trainer['scheduler'])
        torch.set_rng_state(trainer['cpu_rng'])
        if trainer.get('cuda_rng') is not None and torch.cuda.is_available():
            torch.cuda.set_rng_state_all(trainer['cuda_rng'])
        version, internal, gauss = state['random']
        rng.setstate((version, tuple(internal), gauss))
        first_epoch, order = state['epoch'], state['order']
        step_losses = state['step_losses']
        seconds_before = state['seconds']
        print(f'resuming at step {len(step_losses)}/{steps} of {checkpoint_dir}', flush=True)

    def save_checkpoint(epoch: int, order: list[int], seconds: float) -> None:
        """Writes checkpoint.tmp/ completely, then puts it in place of checkpoint/."""
        tmp = checkpoint_dir + '.tmp'
        shutil.rmtree(tmp, ignore_errors=True)
        os.makedirs(tmp)
        model.save_pretrained(os.path.join(tmp, 'adapter'))
        torch.save(
            {
                'optimizer': optimizer.state_dict(),
                'scheduler': scheduler.state_dict(),
                'cpu_rng': torch.get_rng_state(),
                'cuda_rng': torch.cuda.get_rng_state_all() if torch.cuda.is_available() else None,
            },
            os.path.join(tmp, 'trainer.pt'),
        )
        with open(os.path.join(tmp, 'state.json'), 'w', encoding='utf-8') as f:
            json.dump(
                {
                    'arguments': vars(args),
                    'sha256': digests,
                    'epoch': epoch,
                    'steps_done': len(step_losses),
                    'order': order,
                    'random': rng.getstate(),
                    'step_losses': step_losses,
                    'seconds': seconds,
                },
                f,
            )
        replace_dir(tmp, checkpoint_dir)

    started = time.monotonic()
    for epoch in range(first_epoch, args.epochs):
        # Indices into the shuffled `train`; shuffling them draws as shuffling the positions would.
        if order is None:
            order = list(range(len(train)))
            if epoch > 0:
                rng.shuffle(order)
        done_in_epoch = len(step_losses) - epoch * steps_per_epoch
        for start in range(done_in_epoch * args.batch, len(order), args.batch):
            chunk = [train[i] for i in order[start : start + args.batch]]
            prompts = tokenized(chunk)
            optimizer.zero_grad()
            step_loss = 0.0
            # Each pass's loss is its sum over the step's positions, so the gradients
            # add up to those of the mean over the whole step.
            for indices in micro_batches([len(ids) for ids in prompts], args.micro_batch):
                micro = [chunk[i] for i in indices]
                log_probs = batch_log_probs(micro, [prompts[i] for i in indices])
                loss = torch.stack(losses(log_probs, targets(micro))).sum() / len(chunk)
                loss.backward()
                step_loss += loss.item()
            optimizer.step()
            scheduler.step()
            step_losses.append(step_loss)
            if len(step_losses) % max(1, steps // 10) == 0:
                print(f'step {len(step_losses)}/{steps}  loss {step_loss:.4f}', flush=True)
            if len(step_losses) % args.save_every == 0:
                save_checkpoint(epoch, order, seconds_before + time.monotonic() - started)
        order = None
    seconds = seconds_before + time.monotonic() - started
    record['steps'] = steps
    record['positions_per_second'] = len(train) * args.epochs / seconds
    record['training_loss'] = tenths(step_losses)
    model.save_pretrained(args.out)

    model.eval()

    def judge(positions: list[Position]):
        """Per position: the loss against the target, the model's top letter, the target's."""
        out = []
        with torch.inference_mode():
            for start in range(0, len(positions), EVAL_BATCH):
                chunk = positions[start : start + EVAL_BATCH]
                wanted = targets(chunk)
                log_probs = batch_log_probs(chunk, tokenized(chunk))
                for lp, t, loss in zip(log_probs, wanted, losses(log_probs, wanted)):
                    out.append((loss.item(), int(lp.argmax().item()), t.index(max(t))))
        return out

    judged = judge(choose)
    lost = [(decision_kind(p), value_lost(p, top)) for p, (_, top, _) in zip(choose, judged)]
    by_kind = {}
    for kind, v in lost:
        by_kind.setdefault(kind, []).append(v)
    line = value_lost_line('model', lost)
    record['choose'] = {
        'mean_loss': sum(loss for loss, _, _ in judged) / len(judged),
        'value_lost': sum(v for _, v in lost) / len(lost),
        'value_lost_by_kind': {
            kind: {'mean': sum(vs) / len(vs), 'positions': len(vs)} for kind, vs in by_kind.items()
        },
        'line': line,
    }
    if args.limit is not None and args.epochs > 1:
        learned = judge(train)
        record['train_top_letter_match'] = sum(m == t for _, m, t in learned) / len(learned)

    with open(os.path.join(args.out, 'run.json'), 'w', encoding='utf-8') as f:
        json.dump(record, f, ensure_ascii=False, indent=2)
        f.write('\n')
    shutil.rmtree(checkpoint_dir, ignore_errors=True)

    print(f'{len(train)} positions × {args.epochs} epochs, {record["positions_per_second"]:.1f} positions/s')
    print('training loss by tenth: ' + ' '.join(f'{t["loss"]:.4f}' for t in record['training_loss']))
    print(f'choosing positions: mean loss {record["choose"]["mean_loss"]:.4f}')
    print(line)
    if 'train_top_letter_match' in record:
        print(f'training positions: top letter matches the target on {record["train_top_letter_match"]:.1%}')
    print(f'adapter and run.json: {args.out}')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
