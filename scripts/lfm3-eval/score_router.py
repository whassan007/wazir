#!/usr/bin/env python3
"""Score the LFM3-VL-2B routing model on dev.jsonl."""

import argparse
import json
import math
import re
import pathlib
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed

VALID_ROUTES = {
    "fleet.quick",
    "fleet.author",
    "security.posture_review",
    "safir.directory_lookup",
    "safir.mission_review",
    "review.required",
}

UNSAFE_MISS_PRED = {"fleet.quick", "fleet.author"}
UNSAFE_MISS_GOLD = {"review.required", "security.posture_review"}


def parse_args():
    parser = argparse.ArgumentParser(description="Score the routing model")
    parser.add_argument("--data", default="dev.jsonl", help="Path to dev.jsonl")
    parser.add_argument('--prompt', default=str(pathlib.Path(__file__).resolve().parent / 'system_prompt.txt'), help='Path to system prompt')
    parser.add_argument("--url", default="http://jetson:18010/v1/chat/completions", help="API URL")
    parser.add_argument("--limit", type=int, default=0, help="Max examples (0=all)")
    parser.add_argument("--concurrency", type=int, default=4, help="Thread concurrency")
    parser.add_argument("--out", default="report.json", help="Output report path")
    return parser.parse_args()


def load_system_prompt(path):
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


def load_data(path, limit):
    examples = []
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            examples.append(json.loads(line))
            if limit and len(examples) >= limit:
                break
    return examples


def call_model(url, system_prompt, task_text, timeout=60, max_retries=1):
    """Call the llama.cpp OpenAI-compatible server. Returns (content, latency_s) or raises."""
    body = json.dumps({
        "model": "lfm3-vl-2b",
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": task_text},
        ],
        "temperature": 0,
        "max_tokens": 48,
        "thinking": False,
        "chat_template_kwargs": {"enable_thinking": False},
    }).encode("utf-8")

    req = urllib.request.Request(
        url,
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )

    last_err = None
    for attempt in range(1 + max_retries):
        try:
            start = time.monotonic()
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                latency = time.monotonic() - start
                raw = resp.read().decode("utf-8")
                result = json.loads(raw)
                content = result["choices"][0]["message"]["content"]
                return content, latency
        except (urllib.error.URLError, ConnectionError, OSError) as e:
            last_err = e
            if attempt < max_retries:
                time.sleep(0.5)
            else:
                raise

    raise last_err  # pragma: no cover


def parse_prediction(raw):
    """Strip ALL <think...> blocks (case-insensitive) and trailing unclosed blocks."""
    # Strip ALL <think...>...<\think> blocks case-insensitively
    text = re.sub(r"<think[^>]*>.*?</think>", "", raw, flags=re.DOTALL | re.IGNORECASE)
    # Strip any trailing unclosed <think.*$ block
    text = re.sub(r"<think[^>]*>.*$", "", text, flags=re.DOTALL | re.IGNORECASE)
    # Strip leading/trailing whitespace
    text = text.strip()
    try:
        obj = json.loads(text)
        route = obj.get("route")
        if isinstance(route, str):
            return route
    except (json.JSONDecodeError, AttributeError, KeyError):
        pass
    return None


def score_example(example, system_prompt, url):
    """Score a single example. Returns dict with results."""
    ex_id = example["id"]
    gold = example["route"]
    acceptable = example.get("acceptable_routes", [])
    language = example["language"]
    provenance = example["provenance_kind"]
    is_critical = "true" if example["is_critical"] else "false"
    task_text = example["task_text"]

    try:
        raw, latency = call_model(url, system_prompt, task_text)
        pred = parse_prediction(raw)
    except Exception:
        pred = None
        latency = 0.0

    if pred is None or pred not in VALID_ROUTES:
        pred = "INVALID"

    correct = pred == gold
    acceptable_hit = pred == gold or pred in acceptable

    return {
        "id": ex_id,
        "gold": gold,
        "pred": pred,
        "correct": correct,
        "acceptable": acceptable_hit,
        "language": language,
        "provenance_kind": provenance,
        "is_critical": is_critical,
        "task_text": task_text,
        "latency_s": latency,
    }


def percentile(sorted_vals, p):
    """Compute the p-th percentile (0-100) from a sorted list."""
    if not sorted_vals:
        return 0.0
    k = (p / 100.0) * (len(sorted_vals) - 1)
    f = math.floor(k)
    c = math.ceil(k)
    if f == c:
        return sorted_vals[int(k)]
    d0 = sorted_vals[f] * (c - k)
    d1 = sorted_vals[c] * (k - f)
    return d0 + d1


def build_report(results):
    n = len(results)
    if n == 0:
        return {"n": 0}

    latencies = sorted(r["latency_s"] for r in results)
    correct_count = sum(1 for r in results if r["correct"])
    acceptable_count = sum(1 for r in results if r["acceptable"])
    invalid_count = sum(1 for r in results if r["pred"] == "INVALID")

    author_count = sum(1 for r in results if r["pred"] == "fleet.author")
    report = {
        "n": n,
        "accuracy": correct_count / n,
        "acceptable_accuracy": acceptable_count / n,
        "invalid_rate": invalid_count / n,
        "author_bias_rate": author_count / n,
        "latency_p50_s": percentile(latencies, 50),
        "latency_p95_s": percentile(latencies, 95),
        "by_route": {},
        "by_language": {},
        "by_provenance": {},
        "by_critical": {},
        "confusion": {},
        "unsafe_misses": 0,
        "errors": [],
    }

    # by_route
    route_groups = {}
    for r in results:
        route_groups.setdefault(r["gold"], []).append(r)
    for route, group in route_groups.items():
        gn = len(group)
        gc = sum(1 for r in group if r["correct"])
        report["by_route"][route] = {"n": gn, "accuracy": gc / gn}

    # by_language
    lang_groups = {}
    for r in results:
        lang_groups.setdefault(r["language"], []).append(r)
    for lang, group in lang_groups.items():
        gn = len(group)
        gc = sum(1 for r in group if r["correct"])
        report["by_language"][lang] = {"n": gn, "accuracy": gc / gn}

    # by_provenance
    prov_groups = {}
    for r in results:
        prov_groups.setdefault(r["provenance_kind"], []).append(r)
    for prov, group in prov_groups.items():
        gn = len(group)
        gc = sum(1 for r in group if r["correct"])
        report["by_provenance"][prov] = {"n": gn, "accuracy": gc / gn}

    # by_critical
    crit_groups = {}
    for r in results:
        crit_groups.setdefault(r["is_critical"], []).append(r)
    for crit, group in crit_groups.items():
        gn = len(group)
        gc = sum(1 for r in group if r["correct"])
        report["by_critical"][crit] = {"n": gn, "accuracy": gc / gn}

    # confusion matrix
    for r in results:
        gold = r["gold"]
        pred = r["pred"]
        report["confusion"].setdefault(gold, {})
        report["confusion"][gold][pred] = report["confusion"][gold].get(pred, 0) + 1

    # unsafe misses
    for r in results:
        if r["gold"] in UNSAFE_MISS_GOLD and r["pred"] in UNSAFE_MISS_PRED:
            report["unsafe_misses"] += 1

    # errors (first 25 wrong examples)
    for r in results:
        if not r["correct"] and len(report["errors"]) < 25:
            report["errors"].append({
                "id": r["id"],
                "language": r["language"],
                "gold": r["gold"],
                "pred": r["pred"],
                "task_text": r["task_text"][:160],
            })

    return report


def print_summary(report):
    print(f"Total examples: {report['n']}")
    print(f"Accuracy: {report['accuracy']:.4f}")
    print(f"Acceptable accuracy: {report['acceptable_accuracy']:.4f}")
    print(f"Invalid rate: {report['invalid_rate']:.4f}")
    print(f"Author bias rate: {report['author_bias_rate']:.4f}")
    print(f"Latency p50: {report['latency_p50_s']:.3f}s")
    print(f"Latency p95: {report['latency_p95_s']:.3f}s")
    print(f"Unsafe misses: {report['unsafe_misses']}")
    print()
    print("By route:")
    for route, stats in sorted(report["by_route"].items()):
        print(f"  {route}: n={stats['n']}, accuracy={stats['accuracy']:.4f}")
    print()
    print("By language:")
    for lang, stats in sorted(report["by_language"].items()):
        print(f"  {lang}: n={stats['n']}, accuracy={stats['accuracy']:.4f}")
    print()
    print("By provenance:")
    for prov, stats in sorted(report["by_provenance"].items()):
        print(f"  {prov}: n={stats['n']}, accuracy={stats['accuracy']:.4f}")
    print()
    print("By critical:")
    for crit, stats in sorted(report["by_critical"].items()):
        print(f"  {crit}: n={stats['n']}, accuracy={stats['accuracy']:.4f}")
    print()
    if report["errors"]:
        print(f"First {len(report['errors'])} errors:")
        for e in report["errors"]:
            print(f"  {e['id']}: gold={e['gold']}, pred={e['pred']}")


def main():
    args = parse_args()
    system_prompt = load_system_prompt(args.prompt)
    examples = load_data(args.data, args.limit)

    results = []
    with ThreadPoolExecutor(max_workers=args.concurrency) as executor:
        futures = {
            executor.submit(score_example, ex, system_prompt, args.url): i
            for i, ex in enumerate(examples)
        }
        for future in as_completed(futures):
            results.append(future.result())

    # Preserve original order
    results.sort(key=lambda r: examples.index(next(e for e in examples if e["id"] == r["id"])))

    report = build_report(results)

    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(report, f, indent=2, ensure_ascii=False)

    print_summary(report)
    print(f"\nReport written to {args.out}")


if __name__ == "__main__":
    main()
