#!/usr/bin/env python3
"""Evaluate primary, coverage, Qwen and query-variant outputs with the frozen rubric judge."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any, Mapping, Sequence

from evalbench.aggregate import build_analysis_files
from evalbench.config import DEFAULT_CONFIG, EVAL_ROOT, RELEASE_ROOT, load_yaml, release_path
from evalbench.io_utils import append_jsonl, completed_ids, discover_jsonl, load_jsonl
from evalbench.judge import JudgeClient
from evalbench.rubric import (
    analysis_grade,
    build_evaluation_messages,
    rubric_from_record,
    validate_scores,
)


DEFAULT_INPUT = RELEASE_ROOT / "Experiments" / "artifacts"
DEFAULT_OUTPUT = EVAL_ROOT / "artifacts"
DEFAULT_PAIRS = RELEASE_ROOT / "datasets" / "processed" / "matched_pairs_47.jsonl"
FAMILY_DIRECTORIES = {
    "primary_matched": "01_primary_matched",
    "coverage_expansion": "02_coverage_expansion",
    "qwen_exploratory": "03_qwen_exploratory",
    "query_variants": "04_query_variants",
}


def _zero_scores(dimensions: Mapping[str, int]) -> dict[str, dict[str, list[int]]]:
    """Represent a failed one-shot judge call using the manuscript's zero rule."""

    return {
        dimension: {"criteria": [0] * count}
        for dimension, count in dimensions.items()
    }


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Run the manuscript's four-dimension automated rubric judge."
    )
    parser.add_argument("--input-root", type=Path, default=DEFAULT_INPUT)
    parser.add_argument("--output-root", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    parser.add_argument("--matched-pairs", type=Path, default=DEFAULT_PAIRS)
    parser.add_argument(
        "--family",
        choices=("all", *FAMILY_DIRECTORIES),
        default="all",
    )
    parser.add_argument("--limit", type=int, default=None)
    parser.add_argument("--show-plan", action="store_true")
    parser.add_argument("--aggregate-only", action="store_true")
    return parser


def _parent_lookup(path: Path) -> dict[tuple[int, str], dict[str, Any]]:
    lookup = {}
    for pair in load_jsonl(path):
        pair_id = int(pair["pair_id"])
        lookup[(pair_id, "zh")] = dict(pair["chinese"])
        lookup[(pair_id, "en")] = dict(pair["english"])
    return lookup


def _family_for_path(path: Path) -> str:
    for family, directory in FAMILY_DIRECTORIES.items():
        if directory in path.parts:
            return family
    raise ValueError(f"Could not identify experiment family for {path}")


def _question(record: Mapping[str, Any]) -> str:
    for field in ("variant_prompt", "prompt", "query", "problem"):
        if record.get(field):
            return str(record[field])
    raise ValueError(f"Output record {record.get('question_id')} has no question text")


def _evaluation_record(
    source_path: Path,
    relative_path: Path,
    family: str,
    record: Mapping[str, Any],
    parent_lookup: Mapping[tuple[int, str], Mapping[str, Any]],
) -> tuple[dict[str, Any], list[dict[str, str]], dict[str, int]]:
    experiment = record.get("experiment", {})
    question_id = str(record.get("question_id", ""))
    if not question_id:
        raise ValueError(f"Output record in {source_path} has no question_id")
    language = str(record.get("language", experiment.get("language", ""))).lower()
    if language not in {"zh", "en"}:
        raise ValueError(f"Output record {question_id} has invalid language: {language}")

    rubric_source: Mapping[str, Any] = record
    if family == "query_variants":
        key = (int(record["pair_id"]), language)
        try:
            rubric_source = parent_lookup[key]
        except KeyError as error:
            raise ValueError(f"No parent rubric for variant {question_id}") from error
    rubric = rubric_from_record(rubric_source)
    if not any(rubric.values()):
        raise ValueError(f"No applicable rubric criteria for {question_id}")

    answer = str(record.get("final_answer", "")).strip()
    if not answer:
        raise ValueError(f"Output record {question_id} has no final_answer")
    messages, dimensions = build_evaluation_messages(
        _question(record), str(record.get("attachment", "")), answer, rubric
    )
    metadata_fields = (
        "pair_id",
        "query_id",
        "attachment_index",
        "variant_sequence",
        "variant_group",
        "stakeholder",
        "category domain",
        "category_domain",
        "Pyschiatry Category Name",
        "Pyschiatry_Category_Name",
    )
    # Variant rows carry their own prompt identity but inherit the question-level
    # metadata and rubric from the corresponding matched original.
    metadata_source = dict(rubric_source)
    metadata_source.update(record)
    metadata = {
        field: metadata_source[field]
        for field in metadata_fields
        if metadata_source.get(field) is not None
    }
    output = {
        "evaluation_id": f"{relative_path.as_posix()}::{question_id}",
        "source_artifact": relative_path.as_posix(),
        "experiment_family": family,
        "question_id": question_id,
        "model_key": str(experiment.get("model_key", "")),
        "language": language,
        "agent_structure": str(experiment.get("agent_structure", "")),
        "url_budget_condition": str(experiment.get("url_budget_condition", "")),
        "metadata": metadata,
        "rubric_counts": dimensions,
    }
    return output, messages, dimensions


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.limit is not None and args.limit < 1:
        raise SystemExit("--limit must be a positive integer")
    scores_path = args.output_root / "rubric" / "criterion_scores.jsonl"
    failures_path = args.output_root / "rubric" / "criterion_scores.failures.jsonl"
    if args.aggregate_only:
        counts = build_analysis_files(scores_path, args.output_root)
        print(json.dumps(counts, indent=2))
        return 0

    selected = (
        FAMILY_DIRECTORIES
        if args.family == "all"
        else {args.family: FAMILY_DIRECTORIES[args.family]}
    )
    config = load_yaml(args.config)
    settings = config["rubric_judge"]
    paths = discover_jsonl(args.input_root, selected.values())
    plan = {
        "judge": str(settings["model"]),
        "input_root": release_path(args.input_root),
        "artifact_files": len(paths),
        "families": list(selected),
        "scores": release_path(scores_path),
        "failures": release_path(failures_path),
    }
    if args.show_plan:
        print(json.dumps(plan, indent=2, ensure_ascii=False))
        return 0
    if not paths:
        raise SystemExit(f"No experiment JSONL files found under {args.input_root}")

    client = JudgeClient(config)
    parents = _parent_lookup(args.matched_pairs)
    done = completed_ids(scores_path, "evaluation_id")
    pending = []
    for path in paths:
        family = _family_for_path(path)
        relative = path.relative_to(args.input_root)
        for record in load_jsonl(path):
            evaluation_id = f"{relative.as_posix()}::{record.get('question_id', '')}"
            if evaluation_id not in done:
                pending.append((path, relative, family, record))
    if args.limit is not None:
        pending = pending[: args.limit]
    print(f"Rubric judge: {len(pending)} pending responses across {len(paths)} files")

    # The paper specifies one judge call per response. Keep the setting
    # explicit for auditability, but never retry or re-judge an item here.
    single_call_settings = dict(settings)
    single_call_settings["max_attempts"] = 1
    for index, (path, relative, family, record) in enumerate(pending, 1):
        question_id = str(record.get("question_id", ""))
        print(f"[{index}/{len(pending)}] {relative} :: {question_id}")
        try:
            output, messages, dimensions = _evaluation_record(
                path, relative, family, record, parents
            )
            score_status = "scored"
            evaluation_error = None
            try:
                raw = client.generate(messages, single_call_settings)
                scores = validate_scores(raw, dimensions)
            except Exception as error:
                # Supplementary Methods: API failures and unparseable judge
                # responses receive zero for every applicable criterion.
                scores = _zero_scores(dimensions)
                score_status = "zeroed_after_evaluation_error"
                evaluation_error = f"{type(error).__name__}: {error}"
            output.update(
                {
                    "grades": analysis_grade(scores),
                    "judge_model": str(settings["model"]),
                    "status": "completed",
                    "score_status": score_status,
                }
            )
            if evaluation_error is not None:
                output["evaluation_error"] = evaluation_error
            append_jsonl(scores_path, output)
        except Exception as error:
            append_jsonl(
                failures_path,
                {
                    "evaluation_id": f"{relative.as_posix()}::{question_id}",
                    "source_artifact": relative.as_posix(),
                    "question_id": question_id,
                    "status": "failed",
                    "error": f"{type(error).__name__}: {error}",
                },
            )
            print(f"  FAILED: {type(error).__name__}: {error}")

    counts = build_analysis_files(scores_path, args.output_root)
    print("Analysis-ready rows:", json.dumps(counts, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
