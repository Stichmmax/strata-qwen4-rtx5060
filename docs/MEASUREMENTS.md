# Measurements / Замеры

Every number below was taken on the reference PC, not copied from another card.

## Reference PC

| Part | |
|---|---|
| GPU | NVIDIA RTX 5060 8 GB (sm_120, GDDR7 448 GB/s, PCIe 4.0 x8: 14.1 GB/s measured host->device) |
| CPU | AMD Ryzen 7 5700X3D, 8 cores / 16 threads, AVX-512 **no**, AVX2 yes |
| RAM | 64 GiB = 4 x 16 GiB DDR4-3200 dual-rank (real bandwidth ~40 GB/s) |
| Disk | Samsung 870 EVO SATA SSD |
| OS | Windows 11, pagefile 16 GiB fixed after step 1 |
| Strata | Control 0.1.78, model engine q4_lite 0.1.77 (CUDA 13.0), Terminal 0.1.55 runtime |
| Model | AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF, `AD-Q5_K_M` (26.35 GiB trunk + 14.31 GiB n-gram table) |

## Decode (greedy, 160 tokens, one request)

| Configuration | tok/s |
|---|---:|
| Before pagefile, no CPU share, chunk 512 | 56.7-58.3 |
| After pagefile 16 GiB | 57.7-58.3 |
| ... plus draft vocabulary (English/code + Cyrillic) | 62.1-62.3 (English), 64.9-66.0 (Russian) |
| Chinese, CJK **not** in the draft subset | 39.9-50.1 |

Run-to-run spread within one language is 15-25%: more template-like text and repeated phrases accept more drafts.
Draft acceptance measured: 70% without the subset, 76% with it (84/111, 87/115 accepted).

## Prefill

| Configuration | tok/s | prompt chunk |
|---|---:|---:|
| Before pagefile (commit limit 68.4 GiB, 10.2 GiB free) | 412 | 512 |
| After pagefile 16 GiB (commit limit 79.9 GiB, 23.5 GiB free) | **703.6** | **1024** |

12 820-token prompt read in 17.4 s after the change (needle at the start found, answer `8472-АЛЬФА`).
Reading 262 144 tokens therefore costs about 6 minutes; later turns resume from the prompt cache in milliseconds.

## Memory and VRAM

| | |
|---|---|
| RAM used while serving | 51.1 / 63.9 GiB |
| Experts loaded into RAM | 22.62 GiB at 0.52 GiB/s (113 s) |
| KV cache | 2.58 GiB pinned RAM; 16 384 of 262 144 cells in VRAM (`--kv-resident 16384`); 99.4-99.8% of attention block reads hit VRAM |
| Expert cache | 518-531 slots of 10 240 (about 1.0 GiB VRAM), hit rate 45-46% |
| MTP drafter | 542 MiB VRAM (432 experts + 61 dense) |
| VRAM free while serving | ~700-790 MiB |
| First start | 2.5-3 minutes; later starts about the same (weights are read from disk each time) |

## What costs what (one decoded token, ~17 ms)

| Part | Time | Where |
|---|---:|---|
| Dense trunk, attention, router, head | ~3-4 ms | GPU |
| Expert misses (54% of 320 routed experts, 2.58 MB each) | **~12-13 ms** | CPU, 7 AVX2 workers, from RAM |
| Experts routed to the GPU over PCIe (`pcie_frac 0.15`) | ~1-2 ms | GPU over PCIe 4.0 x8 |
| Attention over KV | ~1 ms | GPU, 99.7% from VRAM |

The engine's own figure: `the CPU pool takes 65 us per missed expert (36.3 GB/s of expert bytes)`.
That is close to the RAM limit, so decode is bound by CPU + DDR4 bandwidth, not by the GPU.
