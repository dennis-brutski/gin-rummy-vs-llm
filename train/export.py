"""Saves the base model, with a LoRA adapter merged into it if one is given, and its tokenizer
in bf16, ready for llama.cpp's converter to GGUF (see README.md, "Export").

    uv run export.py --base Qwen/Qwen3.5-0.8B --adapter run/adapter --out merged

Arguments are checked before torch is imported; wrong ones exit 2.
"""

import argparse
import sys


def parse(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description='Merge a LoRA adapter into its base model and save it.')
    parser.add_argument('--base', required=True, help='Hugging Face id or directory of the base model')
    parser.add_argument('--adapter', help='directory of a LoRA adapter (default: none, the base as it is)')
    parser.add_argument('--out', required=True, help='directory for the model and tokenizer')
    return parser.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse(argv)

    import torch

    from gin_train.model import load

    # float32: merging in bf16 would add rounding error.
    model, tokenizer = load(args.base, args.adapter, dtype=torch.float32)
    if args.adapter:
        model = model.merge_and_unload()
    model.to(torch.bfloat16).save_pretrained(args.out)
    tokenizer.save_pretrained(args.out)
    print(f'saved: {args.out}')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
