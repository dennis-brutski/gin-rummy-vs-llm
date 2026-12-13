"""The model, its prompt tokens and its letter probabilities, as LlamadartClient reads them.

Needs torch, transformers and peft (`uv run`); the repo's checks only check its syntax.
"""

import functools

import torch
from transformers import AutoModelForCausalLM, AutoTokenizer

from gin_train.data import Position


def load(base: str, adapter: str | None = None, dtype: torch.dtype = torch.bfloat16):
    """The model `base` (a Hugging Face id or a directory) in `dtype`, on the GPU when there is
    one, with the LoRA adapter in the directory `adapter` if given; and its tokenizer."""
    tokenizer = _tokenizer(base)
    device = 'cuda' if torch.cuda.is_available() else 'cpu'
    model = AutoModelForCausalLM.from_pretrained(base, dtype=dtype).to(device)
    if adapter:
        from peft import PeftModel

        model = PeftModel.from_pretrained(model, adapter)
    model.eval()
    return model, tokenizer


@functools.lru_cache(maxsize=None)
def _tokenizer(base: str):
    """The tokenizer of `base`, loaded once."""
    return AutoTokenizer.from_pretrained(base)


def prompt_ids(tokenizer, p: Position, with_rules: bool) -> list[int]:
    """The tokens of the chat prompt the model answers, as `LlamadartClient` builds it: a
    system message only with the rules and when there is a system text (an empty one would
    still add its markers), then the user message, the assistant's turn opened, thinking off."""
    messages = []
    if with_rules and p.system:
        messages.append({'role': 'system', 'content': p.system})
    messages.append({'role': 'user', 'content': p.user})
    text = tokenizer.apply_chat_template(
        messages,
        tokenize=False,
        add_generation_prompt=True,
        enable_thinking=False,
    )
    # The template writes its own markers; llama.cpp adds no BOS to Qwen prompts either.
    return list(tokenizer(text, add_special_tokens=False)['input_ids'])


def letter_ids(tokenizer, n: int) -> list[int]:
    """The first token of each letter `A`, `B`, … (n of them), encoded without special
    tokens, as `_score` in `LlamadartClient` does. Asserts that they all differ."""
    ids = [tokenizer.encode(chr(ord('A') + i), add_special_tokens=False)[0] for i in range(n)]
    assert len(set(ids)) == n, f'letters share a first token: {ids}'
    return ids


def letter_log_probs(model, batch: list[list[int]], counts: list[int]) -> list[torch.Tensor]:
    """Each prompt's log-probabilities of its first `counts[i]` letters at the next token,
    renormalised over those letters (a log-softmax over their logits).

    `batch` holds prompt tokens (from `prompt_ids`), left-padded here into one batch. The
    letter tokens are `letter_ids` of the model's own tokenizer (from the base it was loaded
    from, `model.config.name_or_path`, the same one `load` returns).
    Gradients flow; wrap the call in `torch.inference_mode()` when only measuring.
    """
    assert len(batch) == len(counts), 'one count per prompt'
    letters = letter_ids(_tokenizer(model.config.name_or_path), max(counts))
    device = next(model.parameters()).device
    width = max(len(ids) for ids in batch)
    input_ids = torch.zeros((len(batch), width), dtype=torch.long)
    mask = torch.zeros((len(batch), width), dtype=torch.long)
    for i, ids in enumerate(batch):
        input_ids[i, width - len(ids):] = torch.tensor(ids, dtype=torch.long)
        mask[i, width - len(ids):] = 1
    # Positions count from each prompt's first real token, so padding shifts nothing.
    positions = (mask.cumsum(dim=-1) - 1).clamp(min=0)
    logits = model(
        input_ids=input_ids.to(device),
        attention_mask=mask.to(device),
        position_ids=positions.to(device),
        use_cache=False,
        logits_to_keep=1,
    ).logits[:, -1].float()
    letter_tensor = torch.tensor(letters, dtype=torch.long, device=device)
    return [
        torch.log_softmax(logits[i, letter_tensor[:n]], dim=-1) for i, n in enumerate(counts)
    ]
