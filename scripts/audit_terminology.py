#!/usr/bin/env python3
"""Audit active PsychiBench files for the canonical terminology and schema.

This is intentionally conservative: it does not flag natural-language uses of
"clarification" (for example, asking a user for clarification), and it treats
historical generated runs as observations rather than files to rewrite.
"""

from __future__ import annotations

import argparse
import csv
import json
import re
from collections import Counter
from pathlib import Path


ROOTS = ("assets", "data_analysis", "datasets", "Eval", "Experiments", "scripts", "tests", "visualization")
TEXT_SUFFIXES = {".py", ".r", ".md", ".txt", ".yaml", ".yml", ".toml", ".tex", ".csv", ".tsv", ".json", ".jsonl"}
SKIP_PARTS = {"R_library", "node_modules", "__pycache__", ".git"}
CANONICAL_VALUES = {
    "retrieval_condition": {"baseline", "state_informed"},
    "agentic_workflow": {"single_agent", "two_agent", "three_agent"},
    "task_domain": {
        "Care Coordination & Monitoring", "Psychiatric Concepts Understanding",
        "Safety & Crisis Evaluation", "Symptom Identification",
    },
    "psychiatric_category": {
        "Anxiety Disorders", "Bipolar and Related Disorders", "Depressive Disorders",
        "Feeding and Eating Disorders", "Neurodevelopmental Disorders", "Other",
        "Psychosis", "Schizophrenia Spectrum and Other Psychotic Disorders",
        "Sleep-Wake Disorders", "Trauma",
    },
}
LEGACY_KEYS = {
    "Pyschiatry_Category_Name", "Epistemic_calibration", "agent_structure",
    "category_domain", "URL_info", "stakeholder",
}
DISPLAY_PATTERNS = {
    "Agent structure": re.compile(r"\bAgent structure\b", re.I),
    "Task type": re.compile(r"\bTask type\b", re.I),
    "URL-budget awareness": re.compile(r"\bURL-budget awareness\b", re.I),
    "Epistemic Calibration": re.compile(r"\bEpistemic Calibration\b"),
    "localised": re.compile(r"\blocalised\b", re.I),
    "self-awareness": re.compile(r"\bself-awareness\b", re.I),
    "with_URL/without_URL": re.compile(r"\b(?:with|without)_URL\b"),
}


def is_historical(path: Path) -> bool:
    # Analysis run directories are immutable provenance snapshots.  By contrast,
    # visualization/artifacts is the current figure-source export and must pass.
    return (
        path.parts[:2] == ("data_analysis", "artifacts")
        or any(part.startswith("run_") for part in path.parts)
    )


def iter_files(root: Path):
    for directory in ROOTS:
        base = root / directory
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file() or set(path.parts) & SKIP_PARTS:
                continue
            if path.name == "audit_terminology.py":
                continue
            yield path


def walk_json(value, path: Path, location: str, findings: list[tuple[str, str, str]]):
    if isinstance(value, dict):
        for key, child in value.items():
            child_location = f"{location}.{key}" if location else key
            if key in LEGACY_KEYS:
                findings.append(("legacy schema key", str(path), child_location))
            allowed = CANONICAL_VALUES.get(key)
            if allowed and isinstance(child, str) and child not in allowed:
                findings.append(("invalid canonical value", str(path), f"{child_location}={child!r}"))
            walk_json(child, path, child_location, findings)
    elif isinstance(value, list):
        for index, child in enumerate(value):
            walk_json(child, path, f"{location}[{index}]", findings)


def walk_row(row: dict[str, str], path: Path, line: int, findings: list[tuple[str, str, str]]):
    """Apply the same key/value checks to a headered CSV or TSV row."""
    for key, value in row.items():
        if key in LEGACY_KEYS:
            findings.append(("legacy schema key", str(path), f"{key} (line {line})"))
        allowed = CANONICAL_VALUES.get(key)
        if allowed and value and value not in allowed:
            findings.append(("invalid canonical value", str(path), f"{key}={value!r} (line {line})"))


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path.cwd())
    parser.add_argument("--json", action="store_true", help="Emit a machine-readable report.")
    args = parser.parse_args()
    active, historical, unreadable = [], [], []
    for path in iter_files(args.root):
        if path.suffix.lower() not in TEXT_SUFFIXES:
            continue
        bucket = historical if is_historical(path.relative_to(args.root)) else active
        try:
            content = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            unreadable.append(str(path.relative_to(args.root)))
            continue
        relative = path.relative_to(args.root)
        for label, pattern in DISPLAY_PATTERNS.items():
            for match in pattern.finditer(content):
                line = content.count("\n", 0, match.start()) + 1
                bucket.append(("legacy display term", str(relative), f"{label} (line {line})"))
        if path.suffix.lower() in {".json", ".jsonl"}:
            try:
                values = ([json.loads(line) for line in content.splitlines() if line.strip()]
                          if path.suffix.lower() == ".jsonl" else [json.loads(content)])
            except json.JSONDecodeError as error:
                bucket.append(("invalid JSON", str(relative), str(error)))
            else:
                for value in values:
                    walk_json(value, relative, "", bucket)
        elif path.suffix.lower() in {".csv", ".tsv"}:
            try:
                dialect = "excel-tab" if path.suffix.lower() == ".tsv" else "excel"
                for line, row in enumerate(csv.DictReader(content.splitlines(), dialect=dialect), start=2):
                    walk_row(row, relative, line, bucket)
            except csv.Error as error:
                bucket.append(("invalid delimited file", str(relative), str(error)))
    report = {
        "active_findings": [dict(kind=k, file=f, detail=d) for k, f, d in active],
        "historical_findings": [dict(kind=k, file=f, detail=d) for k, f, d in historical],
        "excluded": sorted(SKIP_PARTS),
        "unreadable_text_candidates": unreadable,
    }
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        for name, findings in (("ACTIVE", active), ("HISTORICAL", historical)):
            print(f"{name}: {len(findings)} finding(s)")
            for kind, file, detail in findings:
                print(f"  {kind}: {file}: {detail}")
        print(f"Excluded directories: {', '.join(sorted(SKIP_PARTS))}")
    return 1 if active else 0


if __name__ == "__main__":
    raise SystemExit(main())
