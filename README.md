# Strata + Qwen4-35B-A3B Uncensored на ПК с RTX 5060 8 ГБ и 64 ГБ RAM

[English version](README.en.md)

Рабочая, измеренная настройка **Qwen4-35B-A3B Uncensored** (GGUF от AtomicChat) на
[Strata](https://github.com/Niko1221/Strata) для обычного ПК: **RTX 5060 8 ГБ, 64 ГБ DDR4, Ryzen 7 5700X3D**.
Всё проверено на этой машине. Числа — оттуда, не с большой карты.

> Неофициальный репозиторий сообщества. Не связан со Strata, Qwen и AtomicChat.
> Модель без цензуры; ответственность за запросы — на вас.

## Что получается (замерено на этом ПК)

Полный отчёт с методикой: [docs/BENCHMARK.md](docs/BENCHMARK.md).

| Метрика | Значение |
|---|---|
| Контекст | **262 144 токена** (native, без rope scaling) |
| Decode, один запрос | **62-67 tok/s** (160 токенов, медиана из 3) |
| Prefill | **554-869 tok/s** в зависимости от размера промпта |
| Время до первого токена | 1.9 с на 1K, 10.9 с на 8K, 34 с на 32K, 138 с на 117K |
| Чтение промпта 256K | ~5.2 минуты (экстраполяция) |
| Иголка в промпте 29K | найдена, точный ответ |
| RAM | 51 из 64 ГиБ |
| VRAM | ~700 МиБ свободно, 550 слотов кэша экспертов |
| Модель на диске | Q5_K_M: 25.5 ГиБ trunk + 14.3 ГиБ n-gram таблица |
| Одновременность | 1 запрос, остальные в очереди |

На том же ПК сборка Unsloth `Q6_K_XL` без тюнинга давала 310-317 tok/s на prefill.
Главный выигрыш — **pagefile и CPU prefill share** (chunk 512 → 1024: prefill 412 → 703 tok/s).

## Зачем этот репозиторий

Strata 0.1.78 умеет запускать Qwen4Exp GGUF от сторонних квантователей, но для сборки AtomicChat это не одна команда.
Опубликованный файл — раскладка llama.cpp: `block_count` 41 (40 trunk-слоёв + встроенный MTP-блок в `blk.40`) и
объединённые тензоры (`attn_qkv_gate`, `ssm_beta_alpha`, `hc_*_down_inject`). Движку `qwen4exp` нужен только trunk,
а объединённые тензоры — раздельные. Старый упаковщик к тому же пишет MTP-блок как 41-й слой, и движок отказывается:

```
native_experts.txt: a malformed line: 40 8 8 ...
```

Этот репозиторий делает преобразование инструментами, которые уже лежат внутри свежей установки Strata
(`qwen4_split_gguf.py`, `iq_pack.py`, `qwen4_mtp_rt.py`, `draft_vocab.py`), и отдаёт готовый run-конфиг и профиль.

## Требования

- Windows 10/11 x64, **NVIDIA RTX 5060 8 ГБ** (или любая CUDA-карта 8 ГБ, sm_75+), **64 ГБ RAM**,
  ~140 ГБ свободно на SSD, куда качается модель.
- Установленный [Strata Terminal](https://github.com/Niko1221/Strata):
  ```powershell
  irm https://github.com/Niko1221/Strata/releases/latest/download/install.ps1 | iex
  ```
  Потом один раз `strata update` и открыть новый терминал.
  Нужны: Control **0.1.78+** (в нём есть `qwen4_split_gguf.py` в `components\control\<ver>\tools`),
  движок модели **q4_lite 0.1.77+**, Terminal со встроенным Python.
- Крайне желательно: pagefile 16 ГБ (шаг 1). Без него prefill примерно на 40% медленнее.

## Быстрый старт

```powershell
git clone https://github.com/Stichmmax/strata-qwen4-rtx5060
cd strata-qwen4-rtx5060

# 1. pagefile 16 ГБ (после скрипта перезагрузка)
powershell -ExecutionPolicy Bypass -File scripts\00-pagefile.ps1

# 2. скачать Q5_K_M (43.65 ГБ, с докачкой и проверкой sha256)
powershell -ExecutionPolicy Bypass -File scripts\01-download.ps1 -Quant Q5_K_M -Dest C:\Strata-data\models\atomic-qwen4

# 3. trunk, pack, MTP-драфтер
powershell -ExecutionPolicy Bypass -File scripts\02-prepare.ps1 -ModelDir C:\Strata-data\models\atomic-qwen4

# 4. run-конфиг и профиль
powershell -ExecutionPolicy Bypass -File scripts\03-install-config.ps1 -ModelDir C:\Strata-data\models\atomic-qwen4 -ApiKey "sk-strata-ваш-ключ"

# 5. запуск
strata serve --profile atomic-q5km
```

Дальше: `http://127.0.0.1:8080/` в браузере, или агент на `http://<ip-в-локалке>:8080/v1`.

## Пять настроек, которые решают

1. **Pagefile 16 ГБ** на SSD. Commit limit 68 → 80 ГиБ. Движок сам берёт chunk 1024 вместо 512 и включает
   CPU prefill share: prefill 412 → 703 tok/s.
2. **`STRATA_PREFILL_CPU_SHARE=1`** и остальной `env` из примера конфига: свободный CPU забирает экспертов,
   которых GPU иначе тянул бы по PCIe 4.0 x8.
3. **Trunk-вид GGUF**, а не опубликованный файл: `qwen4_split_gguf.py` → 40 слоёв, merged-тензоры разделены.
4. **Pack, собранный текущим `iq_pack.py`** из Control 0.1.78 (`--compat-bf16`). Старый упаковщик из Terminal 0.1.55
   делает тот самый «malformed» pack с 41 слоем.
5. **Draft vocabulary держим выключенным.** Подмножество (английский/код + кириллица, 58 963 id) даёт +8% decode,
   но отъедает ~130 МиБ VRAM, кэш экспертов падает 550 → 420 слотов, а prompt chunk срезается 1024 → 256:
   prefill падает 703 → 176 tok/s. Для агентов это плохой размен. Замеры: [docs/BENCHMARK.md](docs/BENCHMARK.md).
   Включается флагом `-DraftVocab` у `scripts\02-prepare.ps1`, если нужен только короткий чат.

## Файлы

```
README.md (этот текст, русский)
README.en.md (английский)
LICENSE                           MIT для скриптов и документации
configs/strata-atomic-qwen4-q5km.example.json   run-конфиг, который читает Strata
bench/bench_qwen4.py              воспроизводимый бенчмарк через API
docs/BENCHMARK.md                 замеры этого ПК: decode, prefill, TTFT, длинный контекст
docs/MEASUREMENTS.md              все замеры и как они сняты
docs/TROUBLESHOOTING.md           ошибки, которые реально были, и их лечение
docs/LANGUAGES.md                 скорость decode по языкам и про draft vocab
scripts/00-pagefile.ps1           pagefile 16384/16384 на C:
scripts/01-download.ps1           параллельная докачка + sha256
scripts/02-prepare.ps1            trunk, pack, tokenizer, MTP-драфтер
scripts/03-install-config.ps1     run-конфиг + `strata profile create`
```

## Как пользоваться из агентов

- OpenAI-совместимый `POST /v1/chat/completions`, Anthropic `POST /v1/messages`, Responses `POST /v1/responses`.
- Имя модели: `qwen4-35b-a3b-uncensored-q5km` (ровно то, что в `model_name` конфига).
- Заголовок `Authorization: Bearer <ваш ключ>`.
- Для быстрых ответов в чате добавляйте в запрос `"reasoning_effort": "off"` — модель отвечает без длинного блока
  размышлений. Для кодинг-агентов оставляйте `high` из конфига.
- Контекст на беседу (262 144). Длинные агентные сессии нормально: первый ход с промптом 100K читается 2-3 минуты,
  следующие ходы поднимаются из кэша промпта за миллисекунды.
- Один запрос за раз. Нужны несколько агентов одновременно — `"parallel": 2` в конфиге (примерно +30% суммарно,
  -10-15% каждому) и учтите RAM: 2 слота по 262K требуют ~5.2 ГиБ pinned KV.

## Честные пределы этого железа

- Decode упирается в CPU: 73% времени токена — чтение весов экспертов на CPU из RAM (~36 ГБ/с из ~40 ГБ/с,
  которые дают 4 планки DDR4-3200). На GPU помещается 518-531 эксперт из 10 240 (5%).
- Prefill упирается в PCIe: chunk 1024 заново читает всех экспертов через PCIe 4.0 x8 (замерено 14.1 ГБ/с).
- Квант Q4/IQ4 той же модели дал бы примерно +20-25% decode и +25-35% prefill; размеры есть в README скрипта
  загрузки. Q5_K_M выбран за качество.
- 500K контекста и несколько одновременных пользователей в 64 ГБ с этой моделью не влезают. 262K x 1 — оптимум.

## Благодарности

- [Strata](https://github.com/Niko1221/Strata) (Niko1221) — движок, сервер, терминал и инструменты конвертации.
- [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B) — базовая модель (Apache-2.0).
- [AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF](https://huggingface.co/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF) —
  abliterated-кванты (Apache-2.0).

MIT для файлов этого репозитория. У модели свои лицензии.
