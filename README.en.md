# Strata + Qwen4-35B-A3B Uncensored on an 8 GB RTX 5060 / 64 GB RAM PC

[Русская версия](README.md)

A working, measured setup for running **Qwen4-35B-A3B Uncensored** (AtomicChat GGUF) on
[Strata](https://github.com/Niko1221/Strata) on a mid-range PC: **RTX 5060 8 GB, 64 GB DDR4, Ryzen 7 5700X3D**.
Everything here was tested on that exact PC. Numbers are from that run, not from a bigger card.

> Unofficial community repo. Not affiliated with Strata, Qwen or AtomicChat.
> The model is uncensored; you are responsible for what you ask it.

## What you get (measured on this PC)

Full report with the method: [docs/BENCHMARK.md](docs/BENCHMARK.md).

| Metric | Value |
|---|---|
| Context window | **262 144 tokens** (native, no rope scaling) |
| Decode, one request | **62-67 tok/s** (160 tokens, median of 3) |
| Prefill | **554-869 tok/s** depending on prompt size |
| Time to first token | 1.9 s at 1K, 10.9 s at 8K, 34 s at 32K, 138 s at 117K |
| 256K prompt read | ~5.2 minutes (extrapolated) |
| Needle in a 29K prompt | found, exact answer |
| RAM used | 51 of 64 GiB |
| VRAM | ~700 MiB free, 550 expert-cache slots |
| Model on disk | Q5_K_M: 25.5 GiB trunk + 14.3 GiB n-gram table |
| Concurrency | 1 request at a time (more queue up) |

The same PC with a plain `Q6_K_XL` Unsloth build and no tuning gave 310-317 tok/s prefill.
The big win is the **pagefile and the CPU prefill share** (chunk 512 → 1024: prefill 412 → 703 tok/s).

## Why this repo exists

Strata 0.1.78 can run a Qwen4Exp GGUF that someone else quantized, but for the AtomicChat build the path is not
one command. The published file is llama.cpp's layout: `block_count` 41 (40 trunk layers + an in-file MTP block in
`blk.40`) and merged tensors (`attn_qkv_gate`, `ssm_beta_alpha`, `hc_*_down_inject`). Strata's `qwen4exp` engine
wants the trunk alone with those tensors split. Its old packer also writes the MTP block as a 41st layer, and the
engine then refuses the pack with:

```
native_experts.txt: a malformed line: 40 8 8 ...
```

This repo does the conversion with the tools that ship inside a current Strata install
(`qwen4_split_gguf.py`, `iq_pack.py`, `qwen4_mtp_rt.py`, `draft_vocab.py`) and hands you a run config and a profile.

## Requirements

- Windows 10/11 x64, **NVIDIA RTX 5060 8 GB** (or any CUDA card with 8 GB and sm_75+), **64 GB RAM**,
  ~140 GB free on the SSD where the model goes.
- [Strata Terminal](https://github.com/Niko1221/Strata) installed:
  ```powershell
  irm https://github.com/Niko1221/Strata/releases/latest/download/install.ps1 | iex
  ```
  Then run `strata update` once and open a new terminal.
  Needed: Control **0.1.78+** (it has `qwen4_split_gguf.py` in `components\control\<ver>\tools`),
  model engine **q4_lite 0.1.77+**, Terminal with its bundled Python.
- Optional but recommended: a 16 GB pagefile (see step 1). Without it prefill is ~40% slower.

## Quick start

```powershell
git clone https://github.com/Stichmmax/strata-qwen4-rtx5060
cd strata-qwen4-rtx5060

# 1. pagefile 16 GB (reboot after this script)
powershell -ExecutionPolicy Bypass -File scripts\00-pagefile.ps1

# 2. download Q5_K_M (43.65 GB, resumable, sha256 checked)
powershell -ExecutionPolicy Bypass -File scripts\01-download.ps1 -Quant Q5_K_M -Dest C:\Strata-data\models\atomic-qwen4

# 3. split trunk, build pack, build the MTP drafter
powershell -ExecutionPolicy Bypass -File scripts\02-prepare.ps1 -ModelDir C:\Strata-data\models\atomic-qwen4

# 4. write the run config and the profile
powershell -ExecutionPolicy Bypass -File scripts\03-install-config.ps1 -ModelDir C:\Strata-data\models\atomic-qwen4 -ApiKey "sk-strata-your-own-key"

# 5. serve
strata serve --profile atomic-q5km
```

Then open `http://127.0.0.1:8080/` or point your agent at `http://<lan-ip>:8080/v1`.

## The five settings that matter

1. **Pagefile 16 GB** on the SSD. Commit limit 68 → 80 GiB. The engine then picks prompt chunk 1024 instead of 512
   and arms the CPU prefill share: prefill 412 → 703 tok/s.
2. **`STRATA_PREFILL_CPU_SHARE=1`** (and the rest of `env` in the config example): the idle CPU takes experts the GPU
   would otherwise stream over PCIe 4.0 x8.
3. **Trunk view GGUF**, not the published file: `qwen4_split_gguf.py` → 40 layers, merged tensors split.
4. **Pack built with the current `iq_pack.py`** from Control 0.1.78 (`--compat-bf16`). An older packer from the
   Terminal 0.1.55 tree produces the malformed-41-layer pack.
5. **Draft vocabulary stays off.** The subset (English/code + Cyrillic, 58 963 ids) gives +8% decode but costs
   ~130 MiB of draft-head VRAM: the expert cache falls 550 → 420 slots and the engine cuts the prompt chunk
   1024 → 256, so prefill falls 703 → 176 tok/s. A bad trade for agent work. Measurements: [docs/BENCHMARK.md](docs/BENCHMARK.md).
   `scripts\02-prepare.ps1 -DraftVocab` builds it if you only need short chats.

## Files

```
README.md (Russian) / README.en.md (this text, English)
LICENSE                           MIT for the scripts and docs
configs/strata-atomic-qwen4-q5km.example.json   the run config Strata reads
bench/bench_qwen4.py              reproducible benchmark through the API
docs/BENCHMARK.md                 this PC's numbers: decode, prefill, TTFT, long context
docs/MEASUREMENTS.md              all measured numbers and how they were taken
docs/TROUBLESHOOTING.md           the errors that actually happened, and their fixes
docs/LANGUAGES.md                 decode speed per language and about the draft subset
scripts/00-pagefile.ps1           pagefile 16384/16384 on C:
scripts/01-download.ps1           resumable parallel download + sha256
scripts/02-prepare.ps1            trunk, pack, tokenizer, MTP drafter
scripts/03-install-config.ps1     run config + `strata profile create`
```

## Using the model from your agents

- OpenAI-compatible: `POST /v1/chat/completions`, Anthropic: `POST /v1/messages`, Responses API: `POST /v1/responses`.
- Model name: `qwen4-35b-a3b-uncensored-q5km` (it is whatever `model_name` says in the config).
- Send `Authorization: Bearer <your key>`.
- For fast chat answers add `"reasoning_effort": "off"` to the request; the model then answers without a long
  thinking block. For coding agents keep the config's `high`.
- Context is per conversation (262 144). Long agent runs are fine; the first turn of a 100K prompt costs ~2-3 minutes
  of reading, later turns resume from the prompt cache in milliseconds.
- One request at a time. If you need several agents at once, set `"parallel": 2` in the config (about 30% more total
  tokens, 10-15% less per request) and expect RAM pressure: 2 slots at 262K need ~5.2 GiB of pinned KV.

## Honest limits of this hardware

- Decode is CPU-bound: 73% of a token's time is expert weights read on the CPU out of RAM (~36 GB/s of the ~40 GB/s
  your 4x DDR4-3200 sticks can do). The GPU only holds 518-531 of 10 240 experts (5%).
- Prefill is PCIe-bound: chunk 1024 re-reads every expert per chunk over PCIe 4.0 x8 (14.1 GB/s measured).
- A Q4/IQ4 quant of the same model would give roughly +20-25% decode and +25-35% prefill; README of the download
  script lists the sizes. Q5_K_M was chosen for quality.
- 500K context and several concurrent users do not fit in 64 GB with this model. 262K x 1 is the sweet spot.

## Credits

- [Strata](https://github.com/Niko1221/Strata) (Niko1221) - the engine, server, terminal and the conversion tools.
- [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) - base model (Apache-2.0).
- [AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF) -
  abliterated quants (Apache-2.0).

MIT for this repo's own files. The model keeps its own licenses.

