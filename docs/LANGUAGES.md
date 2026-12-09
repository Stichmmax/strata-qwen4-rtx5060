# Decode speed per language, and the draft-vocabulary trade-off

The MTP drafter guesses tokens before the main model checks them. Without a `draft_vocab.bin` it guesses over the
full 248 320-token vocabulary; with one, only over the listed subset. A subset makes the draft head cheaper and
accepts more drafts, **but on this 8 GB card it costs VRAM that the expert cache needs** — measured trade-off below.

## What is measured with the recommended config (no subset)

From [BENCHMARK.md](BENCHMARK.md), greedy, 160 tokens, median of 3:

| Case | tok/s | draft acceptance |
|---|---:|---:|
| English essay | 66.6 | ~70% |
| Russian essay | 64.6 | ~76% |
| Python code + explanation | 61.9 | ~65-75% |

Language matters less than the text itself: template-like prose drafts better than code with long identifiers.

## The subset trade-off (measured on the same PC)

An English/code + Cyrillic subset (`draft_vocab.bin`, 58 963 ids) was built and tested:

| | without subset | with subset |
|---|---:|---:|
| Draft acceptance | 70% | 76% |
| Decode, English 160 tokens | 57.7 tok/s | 62.1 tok/s |
| Decode, Russian 160 tokens | ~62-66 tok/s | 64.9-66.0 tok/s |
| Draft-head VRAM | 7 MiB | ~130 MiB |
| Expert cache | 550 slots | 420 slots |
| Prompt chunk | **1024 tokens** | **256 tokens** |
| Prefill on a 12.8K prompt | 703 tok/s | **176 tok/s** |

+8% decode for a 4x slower prefill is a bad trade for agent work (a 256K prompt would read in ~25 minutes instead
of ~5), so the subset is **off by default** in `scripts\02-prepare.ps1`, and the builder needs `-DraftVocab`.

## Building the subset anyway (short chats)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\02-prepare.ps1 -ModelDir C:\Strata-data\models\atomic-qwen4 -DraftVocab
```

To add Chinese/Japanese/Korean instead (or as well):

```powershell
$t = "$env:LOCALAPPDATA\Strata\components\control\<latest>\tools"
$py = "$env:LOCALAPPDATA\Strata\terminal\current\python\python.exe"
& $py "$t\draft_vocab.py" --gguf C:\Strata-data\models\atomic-qwen4\trunk40-Q5_K_M.gguf `
    --base "$env:LOCALAPPDATA\Strata\terminal\current\data\draft_vocab_en.bin" `
    --add cyrillic,cjk --out C:\Strata-data\models\atomic-qwen4\mtp-rt-atomic\draft_vocab.bin
```

For a language in Latin letters (French, German, Spanish...) add a corpus with `--corpus fr1.txt fr2.txt`.
Restart the server after changing the file. Delete `draft_vocab.bin` to go back to the faster prefill.

## Perceived speed is usually thinking, not tok/s

The config uses `effort: "high"`. For a quick chat answer send:

```json
{"reasoning_effort": "off"}
```

(or `"low"`). tok/s stays the same, but the answer no longer includes hundreds of thinking tokens, so it arrives
much sooner. For coding agents keep `high`.
