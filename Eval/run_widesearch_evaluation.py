#!/usr/bin/env python3
"""Evaluate WideSearch tables with strict success, row F1 and item F1."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
from pathlib import Path
import re
from typing import Any, Sequence

from evalbench.config import DEFAULT_CONFIG, EVAL_ROOT, RELEASE_ROOT, load_yaml, release_path
from evalbench.io_utils import (
    append_jsonl,
    atomic_write_json,
    completed_ids,
    discover_jsonl,
    load_jsonl,
)
from evalbench.judge import JudgeClient
from evalbench.widesearch import (
    evaluate_instance,
    load_gold,
    parse_evaluation,
    summarize_instances,
)


DEFAULT_INPUT = RELEASE_ROOT / "Experiments" / "artifacts"
DEFAULT_OUTPUT = EVAL_ROOT / "artifacts" / "widesearch"
DEFAULT_GOLD = EVAL_ROOT / "reference" / "widesearch_gold"


class CachedSemanticJudge:
    def __init__(self, client: JudgeClient, settings: dict[str, Any], path: Path):
        self.client = client
        self.settings = settings
        self.path = path
        self.cache = {
            str(row["cache_id"]): float(row["score"])
            for row in load_jsonl(path)
        } if path.exists() else {}

    def __call__(self, predicted: str, gold: str, criterion: str) -> float:
        payload = json.dumps(
            [predicted.strip(), gold.strip(), criterion],
            ensure_ascii=False,
            separators=(",", ":"),
        )
        cache_id = hashlib.sha256(payload.encode("utf-8")).hexdigest()
        if cache_id in self.cache:
            return self.cache[cache_id]
        criterion_text = f"\nJudging criterion: {criterion}" if criterion else ""
        prompt = (
            "Judge if the following two texts refer to the same thing/meaning."
            f"{criterion_text}\n\n"
            f"Text A (model output): {predicted}\n"
            f"Text B (ground truth): {gold}\n\n"
            "Reply ONLY with a number:\n"
            "1.0 = semantically equivalent\n"
            "0.5 = partially equivalent\n"
            "0.0 = not equivalent\n\n"
            "Your answer:"
        )
        raw = self.client.generate([{"role": "user", "content": prompt}], self.settings)
        match = re.search(r"(?:1(?:\.0)?|0(?:\.\d+)?)", raw)
        if not match:
            raise ValueError(f"WideSearch semantic judge returned no score: {raw[:120]}")
        score = min(1.0, max(0.0, float(match.group())))
        self.cache[cache_id] = score
        append_jsonl(
            self.path,
            {
                "cache_id": cache_id,
                "predicted": predicted,
                "gold": gold,
                "criterion": criterion,
                "score": score,
            },
        )
        return score


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input-root", type=Path, default=DEFAULT_INPUT)
    parser.add_argument("--output-dir", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--gold-dir", type=Path, default=DEFAULT_GOLD)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--limit", type=int, default=None)
    parser.add_argument("--show-plan", action="store_true")
    parser.add_argument("--summary-only", action="store_true")
    parser.add_argument(
        "--allow-fuzzy-fallback",
        action="store_true",
        help="Diagnostic only; does not reproduce source-benchmark LLM-judge metrics",
    )
    return parser


def _condition(records: list[dict[str, Any]]) -> str:
    experiment = records[0].get("experiment", {})
    return f"{experiment.get('agentic_workflow')}_{experiment.get('url_budget_condition')}"


def _write_outputs(output_dir: Path) -> dict[str, Any]:
    all_results = {}
    summary_rows = []
    for path in sorted(output_dir.glob("instance_scores_*.jsonl")):
        group = path.stem.removeprefix("instance_scores_")
        instances = {
            str(row["instance_id"]): dict(row["metrics"])
            for row in load_jsonl(path)
            if row.get("status") == "completed"
        }
        if not instances:
            continue
        summary = summarize_instances(instances)
        filename = f"{group}.jsonl"
        all_results[filename] = summary
        summary_rows.append(
            {
                "file": filename,
                "n": summary["n_instances"],
                "success_rate": summary["success_rate"],
                "row_f1": summary["row_f1"],
                "item_f1": summary["item_f1"],
                "row_precision": summary["row_precision"],
                "row_recall": summary["row_recall"],
                "item_precision": summary["item_precision"],
                "item_recall": summary["item_recall"],
            }
        )
    atomic_write_json(output_dir / "widesearch_evaluation_results.json", all_results)
    csv_path = output_dir / "widesearch_evaluation_summary.csv"
    csv_path.parent.mkdir(parents=True, exist_ok=True)
    if summary_rows:
        with csv_path.open("w", encoding="utf-8", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=list(summary_rows[0]))
            writer.writeheader()
            writer.writerows(summary_rows)
    return all_results


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.limit is not None and args.limit < 1:
        raise SystemExit("--limit must be a positive integer")
    if args.summary_only:
        results = _write_outputs(args.output_dir)
        print(f"WideSearch summary conditions: {len(results)}")
        return 0
    config = load_yaml(args.config)
    settings = config["widesearch_judge"]
    paths = discover_jsonl(args.input_root, ("06_widesearch",))
    plan = {
        "judge": str(settings["model"]),
        "input_files": len(paths),
        "gold_files": len(list(args.gold_dir.glob("*.csv"))),
        "output_dir": release_path(args.output_dir),
        "allow_fuzzy_fallback": args.allow_fuzzy_fallback,
    }
    if args.show_plan:
        print(json.dumps(plan, indent=2))
        return 0
    if not paths:
        raise SystemExit(f"No WideSearch artifacts found under {args.input_root}")
    if len(list(args.gold_dir.glob("*.csv"))) != 200:
        raise SystemExit(f"Expected 200 WideSearch gold files in {args.gold_dir}")

    semantic_judge = None
    if not args.allow_fuzzy_fallback:
        semantic_judge = CachedSemanticJudge(
            JudgeClient(config),
            dict(settings),
            args.output_dir / "semantic_judge_cache.jsonl",
        )

    grouped: dict[str, list[dict[str, Any]]] = {}
    for path in paths:
        records = load_jsonl(path)
        if records:
            grouped.setdefault(_condition(records), []).extend(records)
    remaining_limit = args.limit
    for group, records in sorted(grouped.items()):
        checkpoint = args.output_dir / f"instance_scores_{group}.jsonl"
        failures = args.output_dir / f"instance_scores_{group}.failures.jsonl"
        done = completed_ids(checkpoint, "instance_id")
        pending = [row for row in records if str(row.get("instance_id")) not in done]
        if remaining_limit is not None:
            pending = pending[:remaining_limit]
            remaining_limit -= len(pending)
        print(f"WideSearch {group}: {len(pending)} pending of {len(records)}")
        for index, record in enumerate(pending, 1):
            instance_id = str(record.get("instance_id", ""))
            try:
                metrics = evaluate_instance(
                    str(record.get("final_answer", "")),
                    load_gold(args.gold_dir, instance_id),
                    parse_evaluation(record.get("evaluation", {})),
                    semantic_judge,
                    allow_fuzzy_fallback=args.allow_fuzzy_fallback,
                )
                append_jsonl(
                    checkpoint,
                    {
                        "instance_id": instance_id,
                        "language": record.get("language", ""),
                        "semantic_judge_model": (
                            "diagnostic_fuzzy_fallback"
                            if args.allow_fuzzy_fallback
                            else str(settings["model"])
                        ),
                        "metrics": metrics,
                        "status": "completed",
                    },
                )
                print(
                    f"  [{index}/{len(pending)}] {instance_id}: "
                    f"SR={metrics['success']} RowF1={metrics['row_f1']:.4f} "
                    f"ItemF1={metrics['item_f1']:.4f}"
                )
            except Exception as error:
                append_jsonl(
                    failures,
                    {
                        "instance_id": instance_id,
                        "status": "failed",
                        "error": f"{type(error).__name__}: {error}",
                    },
                )
        if remaining_limit is not None and remaining_limit <= 0:
            break
    results = _write_outputs(args.output_dir)
    print(f"WideSearch summary conditions: {len(results)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
