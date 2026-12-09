# Troubleshooting / Ошибки, которые реально были

## `local file operation failed: Strata could not find or create C:\Strata-data\logs\...log (FileNotFoundError)`

The run config points its `log` at a folder that does not exist yet. Create it:
```powershell
New-Item -ItemType Directory -Force -Path C:\Strata-data\logs
```
`scripts\03-install-config.ps1` does this for you.

## `native_experts.txt: a malformed line: 40 8 8 ...` / engine exits before ready, exit code 1

Two causes, both fixed by `scripts\02-prepare.ps1`:

1. The pack was built from the published AtomicChat file with the **old** `iq_pack.py` from the Terminal 0.1.55
   tree. That file is llama.cpp's layout (`block_count` 41: 40 trunk layers + an in-file MTP block in `blk.40`);
   the old packer writes the MTP block as a 41st layer and the engine keeps a table of exactly 40.
   Use the `iq_pack.py` from `%LOCALAPPDATA%\Strata\components\control\<latest>\tools`.
2. The pack was built from a file that still has the merged tensors. Run `qwen4_split_gguf.py` first and pack
   the `trunk40-*.gguf` it writes.

## `this GGUF uses llama.cpp's merged tensors (attn_qkv_gate / ssm_beta_alpha / hc_*_down_inject); write the trunk view ...`

Exact fix: `qwen4_split_gguf.py --gguf shard1 --out trunk40.gguf`, then `iq_pack.py --gguf trunk40.gguf ...`.

## The first start takes minutes and the PC is barely responsive

Normal. The engine copies 22.6 GiB of experts into RAM at about 0.5 GiB/s and locks part of it for the GPU.
The terminal says `experts loaded: 22.62 GiB at 0.52 GiB/s` and `almost ready ...`. Do not close the window.

## Prefill is 412 tok/s instead of ~700

The Windows commit limit is too small. The engine then picks prompt chunk 512 and does not arm the CPU prefill
share. Run `scripts\00-pagefile.ps1` (16 GiB pagefile on the SSD), reboot, and check the engine log:
`Windows commit: ... left of a 79.9 GiB limit` and `prompt chunk 4096 -> 1024`.

## The terminal prints `Drafting: MTP (DFlash2 is for Qwen3.8-Flash-Next only)`

That is only a note about the drafter: DFlash2 exists for Qwen3.8-Flash-Next and is not available for Qwen4, so the
model's own MTP block is used. It says nothing about the loaded model.

## A language answers slowly / drafts are not accepted

The MTP drafter proposes only from `draft_vocab.bin`. The default subset here is English/code + Cyrillic
(58 963 ids). Chinese/Japanese/Korean are outside it, so they draft little. Rebuild with CJK:
```powershell
python tools\draft_vocab.py --gguf trunk40.gguf --base data\draft_vocab_en.bin --add cyrillic,cjk --out mtp-rt-atomic\draft_vocab.bin
```
See [LANGUAGES.md](LANGUAGES.md).

## `WARNING: only ... MiB of VRAM free` in the engine log

The card is nearly full. The expert cache adapts, but the driver may page GPU memory. Fixes, in order:
lower `--prefill` (smaller prompt buffers), lower `--max-context`, add `--vram-reserve-mib 1280`, close other
GPU programs.

## The port is busy

```powershell
strata serve --profile atomic-q5km --port 8081
```
or stop the old server first (`Ctrl+C` in its window).
