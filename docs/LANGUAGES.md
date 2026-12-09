# Decode speed per language, and how to change the draft subset

The MTP drafter guesses tokens before the main model checks them. It guesses **only from the token subset in
`mtp-rt-atomic/draft_vocab.bin`**; a token outside the subset can never be drafted. A smaller subset makes the
draft head cheaper; a subset without the script you write in makes drafting useless.

This repo builds the subset as **English/code (40 525 ids) + Cyrillic (18 438 ids) = 58 963 ids**.

## Measured on the reference PC (greedy, 160 tokens)

| Language | tok/s | Draft acceptance |
|---|---:|---:|
| Russian | 62.1-66.0 | 76-79% |
| English / code | 48.8-62.3 | 57-76% |
| Chinese | 39.9-50.1 | mostly none (CJK not in the subset) |

The spread inside one language is larger than between languages: template-like text and repeated phrases accept
more drafts. Code with long identifiers is closer to the lower English numbers.

## Add or replace scripts

```powershell
$t = "$env:LOCALAPPDATA\Strata\components\control\<latest>\tools"
$py = "$env:LOCALAPPDATA\Strata\terminal\current\python\python.exe"

# English/code + Cyrillic + Chinese/Japanese/Korean (about 124 700 ids)
& $py "$t\draft_vocab.py" --gguf C:\Strata-data\models\atomic-qwen4\trunk40-Q5_K_M.gguf `
    --base "$env:LOCALAPPDATA\Strata\terminal\current\data\draft_vocab_en.bin" `
    --add cyrillic,cjk --out C:\Strata-data\models\atomic-qwen4\mtp-rt-atomic\draft_vocab.bin
```

For a language in Latin letters (French, German, Spanish...) add a corpus instead of a script:

```powershell
& $py "$t\draft_vocab.py" --gguf <trunk40.gguf> --base <data\draft_vocab_en.bin> `
    --corpus fr1.txt fr2.txt --coverage 0.99 --out <mtp-rt-atomic>\draft_vocab.bin
```

Restart the server after changing the file (`Ctrl+C`, then `strata serve --profile atomic-q5km`).
Bigger subsets draft in more languages but the head is slower; 58-125K ids is the useful range.

## Perceived speed is usually thinking, not tok/s

The config uses `effort: "high"`. For a quick chat answer send:

```json
{"reasoning_effort": "off"}
```

(or `"low"`). tok/s stays the same, but the answer no longer includes hundreds of thinking tokens, so it arrives
much sooner. For coding agents keep `high`.
