#!/usr/bin/env python3
"""Validate the frozen public inputs and write a repository-relative manifest."""

from __future__ import annotations

import hashlib
import json
from pathlib import Path
from typing import Any


ANALYSIS_ROOT = Path(__file__).resolve().parent
RELEASE_ROOT = ANALYSIS_ROOT.parent
DATA_ROOT = ANALYSIS_ROOT / "data_prepare"
MANIFEST_PATH = DATA_ROOT / "input_manifest.json"

EXPECTED_JSON_ROWS = {
    "matched/Complex_grades_summarize_polished_audit_value_corrected.json": 708,
    "coverage_expansion/Complex_unmatched_grades.json": 144,
    "variants/stability_robustness_grades_summarize_polished_audit.json": 25_200,
}
EXPECTED_JSONL_ROWS = {
    "human_validation/human_ICC_annotator_1_No4_5_43_44.jsonl": 248,
    "human_validation/human_ICC_annotator_2_No4_5_43_44.jsonl": 248,
    "human_validation/human_ICC_annotator_3_No4_5_43_44.jsonl": 248,
    "human_validation/model_ICC_source_No4_5_43_44.jsonl": 248,
    "persist_transfer/eval/eval_single_with.jsonl": 1_356,
    "persist_transfer/eval/eval_single_without.jsonl": 1_356,
    "persist_transfer/eval/eval_two_with.jsonl": 1_354,
    "persist_transfer/eval/eval_two_without.jsonl": 1_356,
    "persist_transfer/eval/eval_three_with.jsonl": 1_356,
    "persist_transfer/eval/eval_three_without.jsonl": 1_356,
}
OTHER_REQUIRED_FILES = (
    "coverage_expansion/Complex_unmatched_criteria_reference.csv",
    "coverage_expansion/Complex_unmatched_grades_audit.csv",
    "coverage_expansion/Complex_unmatched_grades_manifest.json",
    "persist_transfer/eval/summary.csv",
    "widesearch_transfer/widesearch_evaluation_results.json",
    "widesearch_transfer/widesearch_evaluation_summary.csv",
)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def json_rows(path: Path) -> int:
    with path.open("r", encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, list):
        raise ValueError(f"Expected a JSON array: {path}")
    return len(value)


def jsonl_rows(path: Path) -> int:
    rows = 0
    with path.open("r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, 1):
            if not line.strip():
                continue
            value = json.loads(line)
            if not isinstance(value, dict):
                raise ValueError(f"JSONL row is not an object: {path}:{line_number}")
            rows += 1
    return rows


def entry(relative: str, rows: int | None = None) -> dict[str, Any]:
    path = DATA_ROOT / relative
    if not path.is_file():
        raise FileNotFoundError(f"Required release input is missing: {path}")
    value: dict[str, Any] = {
        "path": path.relative_to(RELEASE_ROOT).as_posix(),
        "size_bytes": path.stat().st_size,
        "sha256": sha256(path),
    }
    if rows is not None:
        value["rows"] = rows
    return value


def main() -> int:
    files: list[dict[str, Any]] = []
    for relative, expected in EXPECTED_JSON_ROWS.items():
        observed = json_rows(DATA_ROOT / relative)
        if observed != expected:
            raise ValueError(f"{relative}: expected {expected} rows, observed {observed}")
        files.append(entry(relative, observed))
    for relative, expected in EXPECTED_JSONL_ROWS.items():
        observed = jsonl_rows(DATA_ROOT / relative)
        if observed != expected:
            raise ValueError(f"{relative}: expected {expected} rows, observed {observed}")
        files.append(entry(relative, observed))
    for relative in OTHER_REQUIRED_FILES:
        files.append(entry(relative))

    wide_path = DATA_ROOT / "widesearch_transfer/widesearch_evaluation_results.json"
    with wide_path.open("r", encoding="utf-8") as handle:
        wide = json.load(handle)
    if len(wide) != 6 or any(value.get("n_instances") != 200 for value in wide.values()):
        raise ValueError("WideSearch input must contain six 200-instance conditions")

    manifest = {
        "manifest_version": 1,
        "path_policy": "repository-relative",
        "input_root": "data_analysis/data_prepare",
        "validation": {
            "status": "passed",
            "matched_rows": 708,
            "coverage_rows": 144,
            "variant_rows": 25_200,
            "persist_generation_failures_excluded": 2,
            "widesearch_conditions": 6,
            "widesearch_instances_per_condition": 200,
        },
        "files": sorted(files, key=lambda item: item["path"]),
    }
    MANIFEST_PATH.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    print(f"Validated {len(files)} release input files: {MANIFEST_PATH}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
