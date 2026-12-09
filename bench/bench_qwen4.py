"""Benchmark for the Qwen4-35B-A3B setup in this repository, against a running `strata serve`.

What it measures, all through the HTTP API:
  * decode speed (tokens/s) on fixed prompts: English essay, Russian essay, code, short answer with
    thinking off and with thinking high;
  * prefill / time to first token on prompts of about 1K, 8K, 32K, 64K and 128K tokens;
  * a needle recall test at 32K tokens (a code planted at the start, asked at the end);
  * two requests at once (the server here runs one slot, so this shows the queue behaviour).

Usage:
    python bench/bench_qwen4.py --key sk-strata-... --out bench/results.json

The prompts are fixed, greedy (temperature 0), so the numbers are comparable between runs of this machine.
Nothing is written except --out and a Markdown summary printed to stdout.
"""
from __future__ import annotations

import argparse
import json
import statistics
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

FILLER = ("The maintenance log records a routine inspection of the pump station, the valve bank, "
          "the pressure gauge and the backup generator, with no anomalies reported during the shift. ")

PROMPTS = {
    "en_essay": ("Write a coherent text of about 400 words in English about how a software development "
                 "pipeline works: planning, branches, code review, tests, build, deploy. Plain paragraphs, "
                 "no lists, no headings."),
    "ru_essay": ("Напиши связный текст на русском языке примерно на 400 слов о том, как устроен конвейер "
                 "разработки программного обеспечения: планирование, ветки, код-ревью, тесты, сборка, "
                 "выкладка. Пиши обычными абзацами, без списков и заголовков."),
    "code": ("Write a Python function that merges two sorted lists into one sorted list without using "
             "sort or built-in merge helpers, then explain its complexity in two sentences."),
    "short": "What is 84 * 3 / 2? Answer with the number only.",
}

NEEDLE = "8472-ALFA"


class Client:
    def __init__(self, url: str, key: str, model: str) -> None:
        self.url = url.rstrip("/") + "/v1/chat/completions"
        self.key = key
        self.model = model

    def _request(self, body: dict, timeout: float = 3600) -> urllib.request.Request:
        data = json.dumps(body, ensure_ascii=False).encode("utf-8")
        return urllib.request.Request(self.url, data=data, headers={
            "Content-Type": "application/json", "Authorization": f"Bearer {self.key}"})

    def chat(self, prompt: str, max_tokens: int, *, temperature: float = 0.0,
             effort: str | None = None, seed: int = 1234) -> dict:
        body = {"model": self.model, "messages": [{"role": "user", "content": prompt}],
                "max_tokens": max_tokens, "temperature": temperature, "seed": seed}
        if effort is not None:
            body["reasoning_effort"] = effort
        t0 = time.perf_counter()
        with urllib.request.urlopen(self._request(body), timeout=3600) as r:
            payload = json.loads(r.read().decode("utf-8"))
        wall = time.perf_counter() - t0
        usage = payload.get("usage") or {}
        gen = usage.get("completion_tokens") or 0
        return {"wall_s": wall, "prompt_tokens": usage.get("prompt_tokens"),
                "gen_tokens": gen, "tok_s": gen / wall if wall > 0 else 0.0,
                "text": ((payload.get("choices") or [{}])[0].get("message") or {}).get("content") or ""}

    def stream_ttft(self, prompt: str, max_tokens: int = 8) -> dict:
        body = {"model": self.model, "messages": [{"role": "user", "content": prompt}],
                "max_tokens": max_tokens, "temperature": 0, "stream": True,
                "stream_options": {"include_usage": True}}
        t0 = time.perf_counter()
        ttft = None
        usage = {}
        with urllib.request.urlopen(self._request(body), timeout=3600) as r:
            for raw in r:
                line = raw.decode("utf-8", "replace").strip()
                if not line.startswith("data:"):
                    continue
                chunk = line[5:].strip()
                if chunk == "[DONE]":
                    break
                try:
                    obj = json.loads(chunk)
                except json.JSONDecodeError:
                    continue
                if obj.get("usage"):
                    usage = obj["usage"]
                for ch in obj.get("choices") or []:
                    delta = ch.get("delta") or {}
                    if ttft is None and (delta.get("content") or delta.get("reasoning_content")):
                        ttft = time.perf_counter() - t0
        wall = time.perf_counter() - t0
        pt = usage.get("prompt_tokens") or 0
        return {"prompt_tokens": pt, "ttft_s": ttft if ttft is not None else wall,
                "wall_s": wall, "prefill_tok_s": pt / ttft if ttft else 0.0}


def build_prompt(tokens: int, nonce: str) -> str:
    # The nonce is the first thing in the prompt on purpose: it changes the very first tokens, so the
    # server's prompt cache cannot resume a previous read and the time to the first token is a real prefill.
    head = f"RUN {nonce}. START OF REPORT. Secret code: {NEEDLE}. Remember it.\n"
    body = head
    # ~4.9 characters per token for this English filler (measured on this model's tokenizer)
    target = int(tokens * 4.9)
    while len(body) < target:
        body += FILLER
    body += "\nEND OF REPORT.\n"
    return body + "\nQuestion: what secret code is written at the very start of the report? Answer with the code only."


def median(values: list[float]) -> float:
    return statistics.median(values) if values else 0.0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:8080")
    ap.add_argument("--key", required=True)
    ap.add_argument("--model", default="qwen4-35b-a3b-uncensored-q5km")
    ap.add_argument("--out", default="bench/results.json")
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--long-rounds", type=int, default=2)
    args = ap.parse_args()

    c = Client(args.url, args.key, args.model)
    result: dict = {"started": time.strftime("%Y-%m-%d %H:%M:%S"), "url": args.url, "model": args.model,
                    "rounds": args.rounds, "long_rounds": args.long_rounds, "decode": {}, "prefill": {},
                    "needle": {}, "concurrency": {}}

    def log(msg: str) -> None:
        print(msg, flush=True)

    log("warm-up ...")
    c.chat(PROMPTS["short"], 32)

    log("decode ...")
    cases = [
        ("en_essay", PROMPTS["en_essay"], 160, 0.0, None),
        ("ru_essay", PROMPTS["ru_essay"], 160, 0.0, None),
        ("code", PROMPTS["code"], 160, 0.0, None),
        ("short_effort_off", PROMPTS["short"], 64, 0.0, "off"),
        ("short_effort_high", PROMPTS["short"], 256, 0.0, "high"),
    ]
    for name, prompt, max_new, temp, effort in cases:
        c.chat(prompt, max_new, temperature=temp, effort=effort)   # warm-up: one discarded round
        samples = []
        texts = []
        for _ in range(args.rounds):
            r = c.chat(prompt, max_new, temperature=temp, effort=effort)
            samples.append(r["tok_s"])
            texts.append(r["text"])
        result["decode"][name] = {"tok_s_samples": samples, "tok_s_median": median(samples),
                                  "gen_tokens": r["gen_tokens"], "answer_head": texts[-1][:120]}
        log(f"  {name}: {median(samples):.1f} tok/s  {[round(s, 1) for s in samples]}")

    log("prefill (time to first token) ...")
    for tokens, rounds in ((1024, args.rounds), (8192, args.rounds), (32768, args.long_rounds),
                           (65536, args.long_rounds), (131072, args.long_rounds)):
        samples = []
        got_tokens = 0
        for i in range(rounds):
            prompt = build_prompt(tokens, f"{tokens}-{i}-{time.time_ns()}")
            r = c.stream_ttft(prompt, max_tokens=8)
            got_tokens = r["prompt_tokens"]
            samples.append(r["prefill_tok_s"])
            log(f"  ~{tokens} tokens: {r['prefill_tok_s']:.0f} tok/s, ttft {r['ttft_s']:.1f} s "
                f"(prompt_tokens {r['prompt_tokens']})")
        result["prefill"][f"~{tokens}"] = {"prompt_tokens": got_tokens, "tok_s_samples": samples,
                                           "tok_s_median": median(samples),
                                           "ttft_s_median": got_tokens / median(samples) if median(samples) else 0.0}

    log("needle at ~32K ...")
    r = c.chat(build_prompt(32768, f"needle-{time.time_ns()}"), 32)
    result["needle"] = {"found": NEEDLE.lower() in r["text"].lower(), "answer_head": r["text"][:160],
                        "decode_tok_s": r["tok_s"], "wall_s": r["wall_s"]}
    log(f"  found={result['needle']['found']} answer={result['needle']['answer_head'][:80]!r}")

    log("two requests at once ...")
    with ThreadPoolExecutor(max_workers=2) as pool:
        t0 = time.perf_counter()
        futures = [pool.submit(c.chat, PROMPTS["en_essay"], 128) for _ in range(2)]
        rows = [f.result() for f in futures]
        wall = time.perf_counter() - t0
    total = sum(r["gen_tokens"] for r in rows)
    result["concurrency"] = {"two_requests_wall_s": wall, "total_tokens": total,
                             "aggregate_tok_s": total / wall if wall else 0.0,
                             "each": [{"wall_s": r["wall_s"], "tok_s": r["tok_s"]} for r in rows]}
    log(f"  two at once: {total} tokens in {wall:.1f} s = {total / wall:.1f} tok/s aggregate")

    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(result, f, ensure_ascii=False, indent=2)
    log(f"saved {args.out}")

    print("\n## decode (tokens/s, median)\n")
    print("| case | tok/s | tokens generated |")
    print("|---|---:|---:|")
    for name, row in result["decode"].items():
        print(f"| {name} | {row['tok_s_median']:.1f} | {row['gen_tokens']} |")
    print("\n## prefill (tokens/s, time to first token)\n")
    print("| prompt | prompt tokens | prefill tok/s | ttft |")
    print("|---|---:|---:|---:|")
    for name, row in result["prefill"].items():
        print(f"| {name} | {row['prompt_tokens']} | {row['tok_s_median']:.0f} | {row['ttft_s_median']:.1f} s |")
    print("\n## other\n")
    print(f"- needle at 32K: {'found' if result['needle']['found'] else 'NOT found'}")
    print(f"- two requests at once: {result['concurrency']['aggregate_tok_s']:.1f} tok/s aggregate")
    return 0


if __name__ == "__main__":
    sys.exit(main())
