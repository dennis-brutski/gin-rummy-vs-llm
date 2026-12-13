"""Writes the model's letter probabilities for the first positions of a prompted file, one
line each: {"seed": …, "letters": [...], "probabilities": [...]}, in letter order. The same
lines as llm_llamadart/bin/probs.dart, for compare_probs.py.

    uv run probs.py --base Qwen/Qwen3.5-0.8B --positions choose.prompted.jsonl --use choose \
        --rules no --count 100 --out python.jsonl

Arguments and the file are checked before torch is imported; wrong ones exit 2.
"""

import argparse
import json
import sys

from gin_train.data import read_positions

BATCH = 8


def parse(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="The model's letter probabilities per position.")
    parser.add_argument('--base', required=True, help='Hugging Face id or directory of the base model')
    parser.add_argument('--adapter', help='directory of a LoRA adapter (default: none)')
    parser.add_argument('--positions', required=True, help='prompted position file (.jsonl)')
    parser.add_argument('--use', required=True, choices=('train', 'choose', 'final'), help='seed range of the file')
    parser.add_argument('--rules', required=True, choices=('yes', 'no'), help='include the rules as system message')
    parser.add_argument('--count', type=int, default=100, help='the first N positions (100)')
    parser.add_argument('--out', required=True, help='output file (.jsonl), overwritten')
    args = parser.parse_args(argv)
    if args.count < 1:
        parser.error('--count must be at least 1')
    return args


def main(argv: list[str]) -> int:
    args = parse(argv)
    try:
        positions = read_positions(args.positions, args.use)[: args.count]
    except (OSError, ValueError) as e:
        print(e, file=sys.stderr)
        return 2
    if not positions:
        print(f'{args.positions}: no positions', file=sys.stderr)
        return 2
    with_rules = args.rules == 'yes'

    import torch

    from gin_train.model import letter_ids, letter_log_probs, load, prompt_ids

    model, tokenizer = load(args.base, args.adapter)
    letters = letter_ids(tokenizer, max(len(p.letters) for p in positions))
    with open(args.out, 'w', encoding='utf-8') as out, torch.inference_mode():
        for start in range(0, len(positions), BATCH):
            chunk = positions[start : start + BATCH]
            log_probs = letter_log_probs(
                model,
                [prompt_ids(tokenizer, p, with_rules) for p in chunk],
                [len(p.letters) for p in chunk],
                letters=letters,
            )
            for p, lp in zip(chunk, log_probs):
                line = {'seed': p.seed, 'letters': p.letters, 'probabilities': lp.exp().tolist()}
                out.write(json.dumps(line, ensure_ascii=False) + '\n')
    print(f'{len(positions)} positions: {args.out}')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
