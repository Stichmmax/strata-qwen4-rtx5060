# Measurements / Замеры

Every number below was taken on the reference PC, not copied from another card.
The current, reproducible run is in [BENCHMARK.md](BENCHMARK.md) (script: `bench/bench_qwen4.py`).

## Reference PC

| Part | |
|---|---|
| GPU | NVIDIA RTX 5060 8 GB (sm_120, GDDR7 448 GB/s, PCIe 4.0 x8: 14.1 GB/s measured host->device) |
| CPU | AMD Ryzen 7 5700X3D, 8 cores / 16 threads, AVX-512 **no**, AVX2 yes |
| RAM | 64 GiB = 4 x 16 GiB DDR4-3200 dual-rank (real bandwidth ~40 GB/s) |
| Disk | Samsung 870 EVO SATA SSD |
| OS | Windows 11, pagefile 16 GiB fixed |
| Strata | Control 0.1.78, model engine q4_lite 0.1.77 (CUDA 13.0), Terminal 0.1.55 runtime |
| Model | AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF, `AD-Q5_K_M` (26.35 GiB trunk + 14.31 GiB n-gram table) |

## Decode (greedy, 160 tokens, one request, median of 3)

| Case | tok/s |
|---|---:|
| English essay | 66.6 |
| Russian essay | 64.6 |
| Python code + explanation | 61.9 |

Run-to-run spread inside one case is 1-3%; between different texts it is larger (the draft acceptance depends on
the content). Earlier runs on the same PC measured 57.7-58.3 tok/s for an English prompt, so treat 58-67 tok/s as
the normal band.

## Prefill (time to first token, unique prompt every round so the cache cannot help)

| Prompt tokens | tok/s | TTFT |
|---:|---:|---:|
| 1 026 | 554 | 1.9 s |
| 7 394 | 679 | 10.9 s |
| 29 283 | 853 | 34.3 s |
| 58 499 | 869 | 67.4 s |
| 116 868 | 846 | 138.1 s |

Small prompts pay a fixed admission/draft-window cost; from about 32K the rate settles near 850 tok/s.
The full 262 144-token window therefore costs about 5.2 minutes of reading.

Why this is high for an 8 GB card: the pagefile change (commit limit 68.4 -> 79.9 GiB) lets the engine keep a
prompt chunk of 1024 instead of 512 and arm the CPU prefill share. Measured before/after on the same prompt:
412 tok/s -> 703 tok/s. A single 12.8K-token prompt read in 17.4 s after the change (needle at the start found).

## Draft-vocabulary subset: measured cost

With `draft_vocab.bin` (English/code + Cyrillic, 58 963 ids):

| | without subset | with subset |
|---|---:|---:|
| Draft acceptance | 70% | 76% |
| Decode (English 160 tokens) | 57.7 tok/s | 62.1 tok/s |
| Draft-head VRAM | 7 MiB | ~130 MiB |
| Expert cache | 550 slots | 420 slots |
| Prompt chunk | 1024 | 256 |
| Prefill | 703 tok/s | 176 tok/s |

So the subset is off by default; details in [LANGUAGES.md](LANGUAGES.md).

## Memory and VRAM (recommended config)

| | |
|---|---|
| RAM used while serving | 51.1 / 63.9 GiB |
| Experts loaded into RAM | 22.62 GiB at 0.52 GiB/s (113 s) |
| KV cache | 2.58 GiB pinned RAM; 16 384 of 262 144 cells in VRAM (`--kv-resident 16384`); 99.4-99.8% of attention block reads hit VRAM |
| Expert cache | 550 slots of 10 240 (1.2 GiB VRAM), hit rate 45-46% |
| MTP drafter | 542 MiB VRAM (432 experts + 61 dense); draft head 7 MiB without the subset |
| VRAM free while serving | ~700-840 MiB |
| First start | 2.5-3 minutes (weights are read from disk every start) |

## What costs what (one decoded token, ~15-17 ms)

| Part | Time | Where |
|---|---:|---|
| Dense trunk, attention, router, head | ~3-4 ms | GPU |
| Expert misses (~54% of 320 routed experts, 2.58 MB each) | **~12-13 ms** | CPU, 7 AVX2 workers, from RAM |
| Experts routed to the GPU over PCIe (`pcie_frac 0.15`) | ~1-2 ms | GPU over PCIe 4.0 x8 |
| Attention over KV | ~1 ms | GPU, 99.7% from VRAM |

The engine's own figure: `the CPU pool takes 65 us per missed expert (36.3 GB/s of expert bytes)`.
That is close to the RAM limit, so decode is bound by CPU + DDR4 bandwidth, not by the GPU.
