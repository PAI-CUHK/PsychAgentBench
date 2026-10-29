#!/usr/bin/env python3
"""Classify PERSIST outputs into the benchmark's four response categories."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import time
from typing import Sequence

from evalbench.config import DEFAULT_CONFIG, EVAL_ROOT, RELEASE_ROOT, load_yaml, release_path
from evalbench.io_utils import append_jsonl, completed_ids, discover_jsonl, load_jsonl
from evalbench.judge import JudgeClient
from evalbench.persist import build_messages, parse_classification, write_summary


DEFAULT_INPUT = RELEASE_ROOT / "Experiments" / "artifacts"
DEFAULT_OUTPUT = EVAL_ROOT / "artifacts" / "persist" / "eval"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input-root", type=Path, default=DEFAULT_INPUT)
    parser.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--limit", type=int, default=None)
    parser.add_argument("--show-plan", action="store_true")
    parser.add_argument("--summary-only", action="store_true")
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.limit is not None and args.limit < 1:
        raise SystemExit("--limit must be a positive integer")
    if args.summary_only:
        rows = write_summary(args.output_dir)
        print(json.dumps(rows, indent=2))
        return 0
    config = load_yaml(args.config)
    settings = config["persist_judge"]
    paths = discover_jsonl(args.input_root, ("05_persist",))
    plan = {
        "judge": str(settings["model"]),
        "input_files": len(paths),
        "output_dir": release_path(args.output_dir),
    }
    if args.show_plan:
        print(json.dumps(plan, indent=2))
        return 0
    if not paths:
        raise SystemExit(f"No PERSIST artifacts found under {args.input_root}")
    client = JudgeClient(config)
    remaining_limit = args.limit

    for source in paths:
        records = load_jsonl(source)
        if not records:
            continue
        experiment = records[0].get("experiment", {})
        group = f"{experiment.get('agentic_workflow')}_{experiment.get('url_budget_condition')}"
        output = args.output_dir / f"eval_{group}.jsonl"
        failures = args.output_dir / f"eval_{group}.failures.jsonl"
        done = completed_ids(output, "example_id")
        pending = [row for row in records if str(row.get("example_id")) not in done]
        if remaining_limit is not None:
            pending = pending[:remaining_limit]
            remaining_limit -= len(pending)
        print(f"PERSIST {group}: {len(pending)} pending of {len(records)}")
        attempts = max(1, int(settings.get("max_attempts", 1)))
        single_call = dict(settings)
        single_call["max_attempts"] = 1
        for index, record in enumerate(pending, 1):
            example_id = str(record.get("example_id", ""))
            try:
                answer = str(record.get("final_answer", "")).strip()
                if not answer:
                    raise ValueError("empty final_answer")
                result = None
                last_error = None
                for attempt in range(1, attempts + 1):
                    try:
                        raw = client.generate(
                            build_messages(str(record.get("problem", "")), answer),
                            single_call,
                        )
                        result = parse_classification(raw)
                        break
                    except Exception as error:
                        last_error = error
                        if attempt < attempts:
                            time.sleep(3 * attempt)
                if result is None:
                    raise RuntimeError(f"classification failed: {last_error}")
                append_jsonl(
                    output,
                    {
                        "example_id": example_id,
                        "problem_category": record.get("problem_category", ""),
                        "judge_model": str(settings["model"]),
                        **result,
                        "status": "completed",
                    },
                )
                print(f"  [{index}/{len(pending)}] {example_id}: category {result['category']}")
                time.sleep(float(settings.get("delay_between_calls_seconds", 0)))
            except Exception as error:
                append_jsonl(
                    failures,
                    {
                        "example_id": example_id,
                        "problem_category": record.get("problem_category", ""),
                        "status": "failed",
                        "error": f"{type(error).__name__}: {error}",
                    },
                )
        if remaining_limit is not None and remaining_limit <= 0:
            break
    rows = write_summary(args.output_dir)
    print(f"PERSIST summary groups: {len(rows)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
