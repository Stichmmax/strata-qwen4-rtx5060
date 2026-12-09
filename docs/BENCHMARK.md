# Benchmark / Бенчмарк

Reproduce: `python bench/bench_qwen4.py --key <your-key> --out bench/results.json`
(raw numbers of this run: [results-2026-12-09.json](results-2026-12-09.json)).

## English

### Method

- All numbers through the HTTP API (`/v1/chat/completions`), the same path an agent uses.
- Greedy (`temperature: 0`), fixed prompts, one request at a time unless stated.
- Decode: 160 generated tokens, one warm-up request discarded, 3 rounds, **median** reported. The repeated
  prompt is served from the prompt cache on rounds 2-3, so the number is pure decode, not prefill.
- Prefill: measured as time to the first streamed token (`stream: true`), 8 max tokens. Every round uses a unique
  nonce as the **first** tokens of the prompt, so the prompt cache cannot resume a previous read. 3 rounds for
  1K/8K, 2 rounds for 32K/64K/128K, median reported. TTFT includes server queue and admission.
- Machine and model: see [MEASUREMENTS.md](MEASUREMENTS.md). 262 144 context, int8 KV, chunk 1024,
  CPU prefill share on, MTP drafter on, **no draft-vocab subset** (see "Rejected option" below).

### Decode, tokens/s (median of 3)

| Case | tok/s | samples |
|---|---:|---|
| English essay, 160 tokens | **66.6** | 66.9 / 65.3 / 66.6 |
| Russian essay, 160 tokens | **64.6** | 64.9 / 64.6 / 63.7 |
| Python code + explanation, 160 tokens | **61.9** | 60.5 / 62.0 / 61.9 |
| Short answer, `reasoning_effort: off` | 4 tokens in ~0.15 s | cache-served prompt, so the rate is not meaningful |
| Short answer, `reasoning_effort: high` | 25 tokens in ~0.45 s | |

Content matters more than language: template-like prose drafts better. Within one case the spread is 1-3%.

### Prefill and time to first token

| Prompt | Prompt tokens | tok/s | TTFT |
|---|---:|---:|---:|
| ~1K | 1 026 | 554 | 1.9 s |
| ~8K | 7 394 | 679 | 10.9 s |
| ~32K | 29 283 | 853 | 34.3 s |
| ~64K | 58 499 | 869 | 67.4 s |
| ~128K | 116 868 | 846 | 138.1 s |

Smaller prompts pay a fixed admission/draft-window cost, so the rate rises with size and settles around
850 tok/s. Extrapolation for the full window: 262 144 tokens ~5.2 minutes (measured 138 s for 116 868).

### Other

| Test | Result |
|---|---|
| Needle `8472-ALFA` planted at the start of a 29K prompt, asked at the end | **found**, exact answer `8472-ALFA` |
| Two requests at once (the server runs one slot) | 256 tokens in 4.94 s, 51.8 tok/s aggregate; the first request 3.0 s at 42.5 tok/s, the second 4.9 s at 25.9 tok/s (it queued) |

### Rejected option: draft-vocabulary subset

A subset of 58 963 ids (English/code + Cyrillic) raised draft acceptance from 70% to 76% and decode from
57.7 to 62.1 tok/s in an earlier session (+8%), **but** it added ~130 MiB of draft-head VRAM, the expert cache
shrank from 550 to 420 slots, and the engine cut the prompt chunk from 1024 to **256 tokens**:
prefill fell to **176 tok/s** (703 -> 176 in the same test), i.e. a 256K prompt would read in ~25 minutes instead
of ~5. For agent work that is a bad trade, so this repository keeps the subset off by default.
The build script still has the option (`-DraftVocab`) if you only chat briefly.

## Русский

### Методика

- Все числа через HTTP API (`/v1/chat/completions`), тот же путь, которым ходит агент.
- Greedy (`temperature: 0`), фиксированные промпты, один запрос за раз, если не сказано иное.
- Decode: 160 токенов, прогрев отбрасывается, 3 раунда, в таблице **медиана**. Повторный промпт на раундах 2-3
  берётся из кэша промпта, поэтому число — чистый decode без prefill.
- Prefill: время до первого токена в стриме (`stream: true`), 8 токенов ответа. В каждый раунд в начало промпта
  подставляется уникальный nonce, чтобы кэш промпта не мог продолжить прошлое чтение. 3 раунда для 1K/8K,
  2 раунда для 32K/64K/128K, медиана. TTFT включает очередь сервера и admission.
- Машина и модель: см. [MEASUREMENTS.md](MEASUREMENTS.md). Контекст 262 144, KV int8, chunk 1024,
  CPU prefill share включён, MTP-драфтер включён, **без draft-vocab подмножества** (см. «Отклонённый вариант»).

### Decode, токенов/с (медиана из 3)

| Случай | tok/s | замеры |
|---|---:|---|
| Английское эссе, 160 токенов | **66.6** | 66.9 / 65.3 / 66.6 |
| Русское эссе, 160 токенов | **64.6** | 64.9 / 64.6 / 63.7 |
| Код на Python + объяснение, 160 токенов | **61.9** | 60.5 / 62.0 / 61.9 |
| Короткий ответ, `reasoning_effort: off` | 4 токена за ~0.15 с | промпт из кэша, скорость не показательна |
| Короткий ответ, `reasoning_effort: high` | 25 токенов за ~0.45 с | |

Содержание текста влияет сильнее языка: шаблонная проза драфтится лучше. Внутри одного случая разброс 1-3%.

### Prefill и время до первого токена

| Промпт | Токенов промпта | tok/s | TTFT |
|---|---:|---:|---:|
| ~1K | 1 026 | 554 | 1.9 с |
| ~8K | 7 394 | 679 | 10.9 с |
| ~32K | 29 283 | 853 | 34.3 с |
| ~64K | 58 499 | 869 | 67.4 с |
| ~128K | 116 868 | 846 | 138.1 с |

На коротких промптах сидит фиксированная стоимость admission и драфт-окна, поэтому с ростом размера
скорость выходит на ~850 tok/s. Экстраполяция на полное окно: 262 144 токена ~5.2 минуты
(замерено 138 с на 116 868).

### Прочее

| Тест | Результат |
|---|---|
| Иголка `8472-ALFA` в начале 29K промпта, вопрос в конце | **найдена**, точный ответ `8472-ALFA` |
| Два запроса сразу (сервер держит один слот) | 256 токенов за 4.94 с, 51.8 tok/s суммарно; первый 3.0 с по 42.5 tok/s, второй 4.9 с по 25.9 tok/s (стоял в очереди) |

### Отклонённый вариант: подмножество draft vocabulary

Подмножество из 58 963 id (английский/код + кириллица) подняло приём драфтов с 70% до 76% и decode с
57.7 до 62.1 tok/s в прошлом сеансе (+8%), **но** добавило ~130 МиБ VRAM под head драфтера, кэш экспертов
сжался с 550 до 420 слотов, и движок срезал prompt chunk с 1024 до **256 токенов**:
prefill упал до **176 tok/s** (703 -> 176 в том же тесте), то есть промпт 256K читался бы ~25 минут вместо ~5.
Для агентной работы это плохой размен, поэтому репозиторий держит подмножество выключенным по умолчанию.
В скрипте сборки опция осталась (`-DraftVocab`), если нужен только короткий чат.
