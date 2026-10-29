#!/usr/bin/env python3
"""Report common problems before publishing the experiment repository."""

from __future__ import annotations

import argparse
import json
import re
from pathlib import Path


TEXT_SUFFIXES = {
    ".py", ".ipynb", ".sh", ".R", ".r", ".md", ".toml", ".yaml", ".yml",
    ".json", ".jsonl", ".csv", ".tsv", ".tex", ".txt", ".example"
}
SECRET_PATTERNS = [
    re.compile(r"sk-[A-Za-z0-9_-]{16,}"),
    re.compile(
        r"(?i)(?:api[_-]?key|access[_-]?token|secret)\s*[\"']?\s*[:=]\s*[\"'][^\"']{8,}[\"']"
    ),
]
ABSOLUTE_PATH_PATTERN = re.compile(
    r"(?<![:A-Za-z0-9])/(?:Users|home|root|media)/[^\s\"']+"
    r"|(?<![A-Za-z0-9])[A-Za-z]:[\\/][^\s\"']+"
)
SKIP_PARTS = {".git", ".venv", "venv", "node_modules"}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("roots", nargs="+", type=Path)
    return parser.parse_args()


def iter_files(roots: list[Path]):
    for root in roots:
        if root.is_file():
            yield root
            continue
        for path in root.rglob("*"):
            if path.is_file() and not any(part in SKIP_PARTS for part in path.parts):
                yield path


def main() -> None:
    args = parse_args()
    secret_files = set()
    absolute_path_files = set()
    notebook_output_files = {}
    backup_files = []
    cache_directories = set()

    for path in iter_files(args.roots):
        if path.suffix in {".bak", ".pyc"}:
            backup_files.append(str(path))
        if "__pycache__" in path.parts:
            cache_directories.add(str(path.parent))
        if path.suffix not in TEXT_SUFFIXES:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        if any(pattern.search(text) for pattern in SECRET_PATTERNS):
            secret_files.add(str(path))
        if ABSOLUTE_PATH_PATTERN.search(text):
            absolute_path_files.add(str(path))

        if path.suffix == ".ipynb":
            try:
                notebook = json.loads(text)
            except json.JSONDecodeError:
                continue
            code_cells_with_outputs = sum(
                1
                for cell in notebook.get("cells", [])
                if cell.get("cell_type") == "code" and cell.get("outputs")
            )
            executed_cells = sum(
                1
                for cell in notebook.get("cells", [])
                if cell.get("cell_type") == "code" and cell.get("execution_count") is not None
            )
            if code_cells_with_outputs or executed_cells:
                notebook_output_files[str(path)] = {
                    "code_cells_with_outputs": code_cells_with_outputs,
                    "executed_cells": executed_cells,
                }

    report = {
        "secret_literal_files": sorted(secret_files),
        "absolute_path_files": sorted(absolute_path_files),
        "notebooks_with_saved_state": notebook_output_files,
        "backup_or_compiled_files": sorted(backup_files),
        "cache_directories": sorted(cache_directories),
    }
    print(json.dumps(report, ensure_ascii=False, indent=2))
    if secret_files:
        raise SystemExit(2)


if __name__ == "__main__":
    main()
