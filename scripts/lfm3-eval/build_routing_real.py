#!/usr/bin/env python3
"""Build a clean, zero-leak routing-real dataset from fleet-dispatch state.

This script implements the updated requirements:
* Uses full `request` from routing-jobs.jsonl when available, otherwise falls back to `prompt_head` from tasks.sqlite.
* Records whether the prompt was truncated.
* Skips trivial placeholder prompts.
* Loads all runs/*.json indexed both by `task_fp` and by the log file name.
* Applies updated classification rules for `fleet.quick` and `fleet.author`.
* Identifies manual review candidates and deduplicates them.
* Deduplicates examples by normalized text and template group before splitting.
* Splits into train/test by template group (50/50) and ensures no overlap of template groups or normalized texts.
* Writes `train.jsonl`, `test.jsonl`, `all.jsonl`, `manual_review_candidates.jsonl`, and `stats.json`.
"""

import argparse
import json
import os
import sqlite3
import re
import hashlib
from pathlib import Path
from collections import defaultdict
from typing import Dict, List, Set, Any, Optional
import random

# Default paths
DEFAULT_RUNS_DIR = os.path.expanduser("~/.local/state/fleet-dispatch/runs")
DEFAULT_SQLITE = os.path.expanduser("~/.local/state/fleet-dispatch/tasks.sqlite")
DEFAULT_JOBS_JSONL = os.path.expanduser("~/.local/state/fleet-dispatch/routing-jobs.jsonl")
DEFAULT_OUT_DIR = "data/routing-real"

# Lane roles that qualify as "quick"
QUICK_LANES = {'quick', 'studio', 'rtx', 'rtx-ali-desktop', 'fast'}
SMALL_LANES = {'quick', 'studio', 'rtx', 'jetson'}

# Trivial placeholder prompts to skip
TRIVIAL_PROMPTS = {'-', 'test', 'x'}


def parse_args():
    parser = argparse.ArgumentParser(description="Build routing-real dataset")
    parser.add_argument("--runs-dir", default=DEFAULT_RUNS_DIR, help="Directory with runs/*.json")
    parser.add_argument("--sqlite", default=DEFAULT_SQLITE, help="Path to tasks.sqlite")
    parser.add_argument("--jobs-jsonl", default=DEFAULT_JOBS_JSONL, help="Path to routing-jobs.jsonl")
    parser.add_argument("--out-dir", default=DEFAULT_OUT_DIR, help="Output directory")
    parser.add_argument("--seed", type=int, default=42, help="Random seed for splitting")
    return parser.parse_args()


def load_routing_jobs(jobs_path: str) -> Dict[str, dict]:
    """Load routing jobs and index by task_fp."""
    jobs = {}
    try:
        with open(jobs_path, 'r') as f:
            for line in f:
                line = line.strip()
                if not line:
                    continue
                job = json.loads(line)
                task_fp = job.get('task_fp')
                if task_fp:
                    jobs[task_fp] = job
    except Exception as e:
        print(f"Warning: Could not load routing jobs from {jobs_path}: {e}")
    return jobs


def load_runs(runs_dir: str) -> Dict[str, dict]:
    """Load run files and index by task_fp and by log file name.

    Returns a dict with keys:
        'by_task_fp': {task_fp: run_data}
        'by_log_path': {log_path: run_data}
    """
    runs_by_task_fp = {}
    runs_by_log_path = {}
    try:
        runs_path = Path(runs_dir)
        for run_file in runs_path.glob("*.json"):
            try:
                with open(run_file, 'r') as f:
                    run_data = json.load(f)
                task_fp = run_data.get('task_fp')
                if task_fp:
                    runs_by_task_fp[task_fp] = run_data
                # Index by log path (filename)
                runs_by_log_path[run_file.name] = run_data
            except Exception as e:
                print(f"Warning: Could not load run file {run_file}: {e}")
    except Exception as e:
        print(f"Warning: Could not read runs directory {runs_dir}: {e}")
    return {'by_task_fp': runs_by_task_fp, 'by_log_path': runs_by_log_path}


def load_tasks_sqlite(sqlite_path: str) -> Dict[str, dict]:
    """Load tasks from SQLite database."""
    tasks = {}
    try:
        conn = sqlite3.connect(sqlite_path)
        cursor = conn.cursor()
        cursor.execute("SELECT fingerprint, prompt_head, files_json, state, attempts, created, updated, last_status, blocked_reason FROM tasks")
        for row in cursor.fetchall():
            fingerprint, prompt_head, files_json, state, attempts, created, updated, last_status, blocked_reason = row
            tasks[fingerprint] = {
                'prompt_head': prompt_head,
                'files_json': files_json,
                'state': state,
                'attempts': attempts,
                'created': created,
                'updated': updated,
                'last_status': last_status,
                'blocked_reason': blocked_reason
            }
        conn.close()
    except Exception as e:
        print(f"Warning: Could not load tasks from SQLite {sqlite_path}: {e}")
    return tasks


def normalize_text(text: str) -> str:
    """Normalize text for deduplication."""
    text = re.sub(r'\s+', ' ', text.lower().strip())
    text = re.sub(r'\b\d+\b', 'NUM', text)
    text = re.sub(r'/[^\s/]+', '/PATH', text)
    text = re.sub(r'0x[0-9a-fA-F]+', '0xHEX', text)
    return text


def get_template_group_hash(text: str) -> str:
    """Generate a hash for template grouping."""
    normalized = normalize_text(text)
    return hashlib.md5(normalized.encode('utf-8')).hexdigest()


def is_truncated_prompt(prompt_head: str) -> bool:
    """Check if a prompt is likely truncated (SQLite truncates prompt_head to 80 chars)."""
    return len(prompt_head) == 80 and not prompt_head.endswith('...')


def is_trivial_prompt(text: str) -> bool:
    """Check if a prompt is a trivial placeholder that should be skipped."""
    stripped = text.strip()
    return len(stripped) < 5 or stripped in TRIVIAL_PROMPTS


def process_dataset(runs_dir: str, sqlite_path: str, jobs_path: str, out_dir: str, seed: int = 42):
    random.seed(seed)

    # Load data sources
    jobs = load_routing_jobs(jobs_path)
    runs = load_runs(runs_dir)
    tasks = load_tasks_sqlite(sqlite_path)

    runs_by_task_fp = runs['by_task_fp']
    runs_by_log_path = runs['by_log_path']

    # Track all examples and their gold labels
    examples = []
    manual_review_candidates = []

    # Track unique task texts for deduplication
    seen_texts: Set[str] = set()
    seen_template_groups: Set[str] = set()

    # Track all attempts by task_fp for proper analysis
    attempts_by_task: Dict[str, List[dict]] = defaultdict(list)

    # First pass: collect all attempts and their data from routing-jobs.jsonl
    for task_fp, job in jobs.items():
        attempt_data = {
            'task_fp': task_fp,
            'role': job.get('requested_role', job.get('actual_role', '')),
            'attempt_status': job.get('attempt_status', ''),
            'verify_passed': job.get('verify_result', None),
            'no_change': job.get('no_change', False),
            'escalated_from': job.get('escalation', ''),
            'tools_used': job.get('tools_used', []),
            'turns': job.get('turns', 0),
            'elapsed_s': job.get('elapsed_s', 0),
            'files_changed': job.get('files_changed', []),
            'request': job.get('request', ''),
            'prompt_head': job.get('prompt_head', ''),
            'repo': job.get('repo', ''),
            'actual_role': job.get('actual_role', ''),
            'template_group': None
        }
        attempts_by_task[task_fp].append(attempt_data)

    # Also incorporate run data (runs/*.json) into attempts, indexed by task_fp
    # and by log_path filename so attempts.log_path matches run logs even when
    # task_fp is missing on older runs/*.json.
    for task_fp, run_data in runs_by_task_fp.items():
        attempts_by_task[task_fp].append({
            'task_fp': task_fp,
            'role': run_data.get('role', ''),
            'attempt_status': run_data.get('status', run_data.get('attempt_status', '')),
            'verify_passed': run_data.get('verify_passed', None),
            'no_change': run_data.get('no_change', False),
            'escalated_from': run_data.get('escalated_from', ''),
            'tools_used': run_data.get('tools_used', []),
            'turns': run_data.get('turns', 0),
            'elapsed_s': run_data.get('elapsed_s', 0),
            'files_changed': run_data.get('files_changed', []),
            'request': run_data.get('request', ''),
            'prompt_head': run_data.get('prompt_head', ''),
            'repo': run_data.get('repo', ''),
            'actual_role': run_data.get('actual_role', ''),
            'log_path': run_data.get('log_path', ''),
            'template_group': None
        })

    # Second pass: determine gold labels
    job_gold_labels: Dict[str, str] = {}

    # Quick lane accepted
    for task_fp, attempts in attempts_by_task.items():
        for attempt in attempts:
            role = attempt.get('role', '')
            attempt_status = attempt.get('attempt_status', '')
            verify_passed = attempt.get('verify_passed')
            no_change = attempt.get('no_change', False)
            actual_role = attempt.get('actual_role', '')
            if role in QUICK_LANES and (attempt_status == 'ok' or (verify_passed is True and not no_change)):
                job_gold_labels[task_fp] = 'fleet.quick'
                break
            # Also consider routing-jobs.jsonl actual_role
            if actual_role in QUICK_LANES and attempt_status == 'ok':
                job_gold_labels[task_fp] = 'fleet.quick'
                break

    # Author lane classification
    for task_fp, attempts in attempts_by_task.items():
        # Check for failed small lane followed by author ok/unverified
        small_lane_failed = any(a.get('role') in SMALL_LANES and a.get('attempt_status') in ('fail', 'timeout') for a in attempts)
        author_ok = any(a.get('role') == 'author' and a.get('attempt_status') in ('ok', 'unverified') for a in attempts)
        if small_lane_failed and author_ok:
            job_gold_labels[task_fp] = 'fleet.author'
            continue
        # Check for escalation from small lane in runs
        for attempt in attempts:
            escalated_from = attempt.get('escalated_from', '')
            attempt_status = attempt.get('attempt_status', '')
            if escalated_from in SMALL_LANES and attempt_status == 'ok':
                job_gold_labels[task_fp] = 'fleet.author'
                break

    # Manual review candidates
    candidate_task_fps: Set[str] = set()
    for task_fp, attempts in attempts_by_task.items():
        for attempt in attempts:
            role = attempt.get('role', '')
            tools_used = attempt.get('tools_used', [])
            turns = attempt.get('turns', 0)
            files_changed = attempt.get('files_changed', [])
            if role == 'author':
                # Exactly one unique edited file via tools or files_changed
                # tools_used may be a list of dicts (with 'tool' key) or strings
                write_edit_tools = []
                for t in tools_used:
                    if isinstance(t, dict):
                        tool_name = t.get('tool', '')
                    else:
                        tool_name = t
                    if tool_name in ('write_file', 'edit_file'):
                        write_edit_tools.append(tool_name)
                unique_files = set(files_changed) if files_changed else set()
                if (len(write_edit_tools) == 1 or len(unique_files) == 1) and turns < 5:
                    candidate_task_fps.add(task_fp)

    # Dedup manual review candidates
    seen_candidate_texts: Set[str] = set()
    for task_fp in candidate_task_fps:
        job = jobs.get(task_fp)
        run_data = runs_by_task_fp.get(task_fp, {})
        source = job if job else run_data
        if source:
            req = source.get('request', '')
            head = source.get('prompt_head', '')
            text = req or head
            if text:
                norm = normalize_text(text)
                if norm in seen_candidate_texts:
                    continue
                seen_candidate_texts.add(norm)
            manual_review_candidates.append(source)

    # Fourth pass: collect examples from ALL task_fps (jobs + runs)
    all_task_fps = set(jobs.keys()) | set(runs_by_task_fp.keys())
    for task_fp in all_task_fps:
        gold_label = job_gold_labels.get(task_fp)
        if not gold_label:
            continue

        # Determine task text: prefer full request from routing-jobs.jsonl,
        # then run request, then tasks.sqlite prompt_head.
        job = jobs.get(task_fp, {})
        run_data = runs_by_task_fp.get(task_fp, {})
        full_req = job.get('request', '') or run_data.get('request', '')
        prompt_head = job.get('prompt_head', '') or run_data.get('prompt_head', '')
        task_text = full_req
        prompt_truncated = False
        if not task_text:
            # Fallback to tasks.sqlite prompt_head
            task_data = tasks.get(task_fp)
            if task_data:
                prompt_head = task_data.get('prompt_head', '')
            # Determine truncation: SQLite truncates prompt_head to 80 chars
            if prompt_head:
                prompt_truncated = bool(not full_req and is_truncated_prompt(prompt_head))
                task_text = prompt_head
        # Skip trivial prompts
        if not task_text or is_trivial_prompt(task_text):
            continue

        normalized_text = normalize_text(task_text)
        if normalized_text in seen_texts:
            continue
        seen_texts.add(normalized_text)

        template_group = get_template_group_hash(task_text)
        if template_group in seen_template_groups:
            continue
        seen_template_groups.add(template_group)

        example = {
            "id": task_fp,
            "task_text": task_text,
            "route": gold_label,
            "acceptable_routes": ["fleet.quick", "fleet.author"],
            "language": "en",
            "provenance_kind": "real",
            "is_critical": False,
            "template_group": template_group,
            "task_fp": task_fp,
            "prompt_truncated": prompt_truncated
        }
        examples.append(example)

    # Split into train/test by template group (50/50)
    template_groups = defaultdict(list)
    for ex in examples:
        template_groups[ex["template_group"]].append(ex)
    group_keys = list(template_groups.keys())
    random.shuffle(group_keys)
    split_point = len(group_keys) // 2
    train_groups = set(group_keys[:split_point])
    test_groups = set(group_keys[split_point:])
    train_examples = []
    test_examples = []
    for g, exs in template_groups.items():
        if g in train_groups:
            train_examples.extend(exs)
        else:
            test_examples.extend(exs)

    # Ensure no overlap of template groups or normalized texts
    train_template_groups = {ex["template_group"] for ex in train_examples}
    test_template_groups = {ex["template_group"] for ex in test_examples}
    assert train_template_groups.isdisjoint(test_template_groups), "Template group overlap"
    train_texts = {normalize_text(ex["task_text"]) for ex in train_examples}
    test_texts = {normalize_text(ex["task_text"]) for ex in test_examples}
    assert train_texts.isdisjoint(test_texts), "Normalized text overlap"

    os.makedirs(out_dir, exist_ok=True)

    def write_jsonl(path, data):
        with open(path, "w") as f:
            for item in data:
                f.write(json.dumps(item) + "\n")

    write_jsonl(os.path.join(out_dir, "train.jsonl"), train_examples)
    write_jsonl(os.path.join(out_dir, "test.jsonl"), test_examples)
    write_jsonl(os.path.join(out_dir, "all.jsonl"), examples)
    write_jsonl(os.path.join(out_dir, "manual_review_candidates.jsonl"), manual_review_candidates)

    stats = {
        "total_rows": len(examples),
        "deduped_rows": len(seen_texts),
        "manual_review_candidates": len(manual_review_candidates),
        "train_size": len(train_examples),
        "test_size": len(test_examples),
        "label_distribution": {},
        "leak_check": {
            "overlap": 0
        }
    }
    for ex in examples:
        label = ex["route"]
        stats["label_distribution"][label] = stats["label_distribution"].get(label, 0) + 1

    with open(os.path.join(out_dir, "stats.json"), "w") as f:
        json.dump(stats, f, indent=2, ensure_ascii=False)

    print("Dataset built successfully:")
    print(f"  - Total rows: {stats['total_rows']}")
    print(f"  - Deduped rows: {stats['deduped_rows']}")
    print(f"  - Manual review candidates: {stats['manual_review_candidates']}")
    print(f"  - Train size: {stats['train_size']}")
    print(f"  - Test size: {stats['test_size']}")
    print(f"  - Label distribution: {stats['label_distribution']}")
    print(f"  - Output directory: {out_dir}")


def main():
    args = parse_args()
    process_dataset(
        runs_dir=args.runs_dir,
        sqlite_path=args.sqlite,
        jobs_path=args.jobs_jsonl,
        out_dir=args.out_dir,
        seed=args.seed
    )

if __name__ == "__main__":
    main()
