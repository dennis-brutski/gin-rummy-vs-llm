# Training on the Windows PC with the RTX 3080

The training tools run best on Linux. Windows can run Linux in a window of its own (WSL), and Linux programs there can use the graphics card. Windows stays as it is.

This guide sets the PC up and measures how fast it trains. The training itself is in `train/README.md`.

**Needed:** Windows 11, or Windows 10 version 21H2 or newer, about 30 GB free disk space, and an hour, mostly downloads.

## 1. Driver

Install the newest Windows driver for the RTX 3080 from <https://www.nvidia.com/drivers/> and restart. **Never install an NVIDIA driver inside Linux:** it would replace the one Windows passes through.

Then open NVIDIA Control Panel, **Manage 3D settings**, and set **CUDA – Sysmem Fallback Policy** to **Prefer No Sysmem Fallback**. Otherwise a run that needs more than the card's memory borrows the PC's memory and becomes about 9× slower without an error; with the setting it stops with `out of memory`.

## 2. Linux

Open PowerShell as administrator:

```powershell
wsl --install -d Ubuntu-24.04
```

Restart when asked. Then open **Ubuntu 24.04** from the Start menu and choose a user name and password. If the download hangs at 0.0%, run `wsl --install --web-download -d Ubuntu-24.04`.

All commands from here on go into the Ubuntu window. Check that Linux sees the card:

```bash
nvidia-smi
```

It must show the RTX 3080 and its memory (10 or 12 GB). If not, run `wsl --update` and then `wsl --shutdown` in PowerShell, and open Ubuntu again.

## 3. Training tools

```bash
sudo apt update && sudo apt install -y curl git gh build-essential
curl -LsSf https://astral.sh/uv/install.sh | sh
source ~/.local/bin/env
gh auth login
mkdir -p ~/git && cd ~/git
gh repo clone dennis-brutski/gin-rummy-vs-llm
cd gin-rummy-vs-llm/train
uv sync
```

- **`build-essential`** brings the C compiler that Triton needs to build its GPU kernels; without it the speed test stops with `Failed to find C compiler`.
- **`gh auth login`:** GitHub.com, HTTPS, yes to Git, log in with a web browser. If the browser does not open, enter the code at <https://github.com/login/device> in Windows. GitHub does not accept the account password for `git`.
- **`uv sync`** installs Python 3.12 and the versions pinned in `train/pyproject.toml` into `train/.venv`.

Keep everything in the Linux home folder. Folders under `/mnt/c` are much slower.

## 4. Speed test

Paste this whole block. It writes the test file:

````bash
cat > ~/speed_test.py <<'END'
# Trains Qwen3.5 0.8B on made-up prompts for a minute: does it run here, how fast, how much memory?
import sys
import time

import torch
from peft import LoraConfig, get_peft_model
from transformers import AutoModelForCausalLM

batch = int(sys.argv[1]) if len(sys.argv) > 1 else 16
steps = int(sys.argv[2]) if len(sys.argv) > 2 else 25
warm_up = 5
tokens = 800  # about one gin prompt without the rules text (about 2,150 characters)

gpu = torch.cuda.is_available()
device = "cuda" if gpu else "cpu"
print("graphics card:", torch.cuda.get_device_name() if gpu else "NOT FOUND, using the processor")

torch.manual_seed(1)
model = AutoModelForCausalLM.from_pretrained("Qwen/Qwen3.5-0.8B", dtype=torch.bfloat16).to(device)
# As train.py: keep fewer intermediate results and compute them again, so a batch fits 10 GB.
model.gradient_checkpointing_enable()
model.enable_input_require_grads()
model = get_peft_model(model, LoraConfig(r=32, lora_alpha=32, target_modules="all-linear"))
model.train()
optimizer = torch.optim.AdamW([p for p in model.parameters() if p.requires_grad], lr=3e-4)

# The same made-up positions every step, so the loss must fall if training works.
prompts = torch.randint(1000, 50000, (batch, tokens), device=device)
answers = torch.randint(0, 20, (batch,), device=device)

for step in range(steps):
    if step == warm_up:
        if gpu:
            torch.cuda.synchronize()
        start = time.time()
    logits = model(input_ids=prompts, use_cache=False, logits_to_keep=1).logits[:, -1].float()
    loss = torch.nn.functional.cross_entropy(logits, answers)
    loss.backward()
    optimizer.step()
    optimizer.zero_grad()
    if step in (0, steps - 1):
        print(f"step {step + 1}: loss {loss.item():.2f}")

if gpu:
    torch.cuda.synchronize()
rate = batch * (steps - warm_up) / (time.time() - start)
print(f"{rate:.1f} positions per second")
print(f"20,000 positions: {20_000 / rate / 60:.0f} minutes, 400,000 positions: {400_000 / rate / 3600:.1f} hours")
if gpu:
    used, total = torch.cuda.max_memory_reserved(), torch.cuda.get_device_properties(0).total_memory
    print(f"graphics memory: {used / 1e9:.1f} of {total / 1e9:.1f} GB")
END
````

Run it. The first run downloads the model, about 1.8 GB:

```bash
cd ~/git/gin-rummy-vs-llm/train && uv run python ~/speed_test.py
```

- **`graphics card:`** must name the RTX 3080.
- **The loss** must fall. If it does, training works.
- **A warning about `causal_conv1d`** is expected. It is a small part of the work, and the fast version has to be compiled.
- **A warning about `chunk_gated_delta_rule`** is not: the fast version is missing, and the test will be much slower.
- **`out of memory`:** try a smaller batch, `speed_test.py 8`.

Send back the last lines. They decide how much training data is realistic. The times are for one pass over the data, with made-up prompts of 800 tokens.

## Later: long runs

- Turn off sleep in Windows (Settings, System, Power) and pause Windows updates.
- Keep the Ubuntu window open: closing it can stop the run.
- Linux gets half of the PC's memory, 16 GB. That should be enough.
- Files are exchanged in Explorer under `\\wsl.localhost\Ubuntu-24.04\home\<name>\git\gin-rummy-vs-llm\train`.

## Worksheets

Trains and judges all runs of the [reasoning trial](../superpowers/specs/2027-01-02-reasoning-first-design.md). Copy `worksheets.jsonl`, `worksheets-choose.jsonl`, `today-train.jsonl` and `today-choose.jsonl` into `train` first, and close programs that use the graphics card.

```bash
cd ~/git/gin-rummy-vs-llm/train && uv sync
uv run worksheets.py --check
uv run trial.py 2>&1 | tee -a trial.log
```

- **`--check`** takes a few minutes at most and must end with `Check passed`.
- **`trial.py`** does one run after the other: first the settings (7 runs), then every format with three seeds (13 more). It stops at the first run that fails.
- **After a stop, start `trial.py` again.** Finished runs stay. A stopped run starts from its beginning: there are no checkpoints.
- **Results** are in `runs/ws/`, one folder a run: `run.json`, `judged.jsonl` and, for worksheets, `judged-helped.jsonl`, where the facts and the guess network's numbers were filled in. Compare runs with `python3 compare_worksheets.py FOLDER FOLDER`.

## What was tested

On 2026-12-13, on the RTX 3080 machine (10 GB, Windows, WSL Ubuntu 24.04, AMD Ryzen 7 5800X3D), the loss fell to 0.00 in every run:

| Prompt tokens | Checkpointing | Batch | Positions per second | Graphics memory |
|---|---|---|---|---|
| 300 | no | 8 | 22.1 | 9.1 GB |
| 300 | no | 16 | 2.4 | 15.8 GB, borrowed from the PC |
| 800 | yes | 8 | 7.4 | 3.6 GB |
| 800 | yes | 16 | 7.4 | 5.2 GB |

With checkpointing the card is the limit, not its memory: 8 and 16 run equally fast. So `train.py` passes 16 positions at a time and adds two of them up into one step of 32 (`--micro-batch`, #98). One pass over 20,000 positions takes about 45 minutes, 400,000 about 15 hours.

Sources: [NVIDIA, CUDA on WSL](https://docs.nvidia.com/cuda/wsl-user-guide/index.html), [Microsoft, Install WSL](https://learn.microsoft.com/en-us/windows/wsl/install), [Unsloth, Qwen3.5](https://unsloth.ai/docs/models/qwen3.5/fine-tune).
