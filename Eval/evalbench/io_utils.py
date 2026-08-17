"""JSON/JSONL discovery and atomic output helpers."""

from __future__ import annotations

import json
import os
from pathlib import Path
import tempfile
from typing import Any, Iterable, Mapping


def load_jsonl(path: str | Path) -> list[dict[str, Any]]:
    resolved = Path(path)
    rows = []
    with resolved.open("r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, 1):
            if not line.strip():
                continue
            try:
                value = json.loads(line)
            except json.JSONDecodeError as error:
                raise ValueError(
                    f"Invalid JSONL in {resolved} at line {line_number}: {error}"
                ) from error
            if not isinstance(value, dict):
                raise ValueError(f"JSONL line is not an object: {resolved}:{line_number}")
            rows.append(value)
    return rows


def append_jsonl(path: str | Path, record: Mapping[str, Any]) -> None:
    resolved = Path(path)
    resolved.parent.mkdir(parents=True, exist_ok=True)
    with resolved.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(dict(record), ensure_ascii=False) + "\n")
        handle.flush()
        os.fsync(handle.fileno())


def completed_ids(path: str | Path, field: str) -> set[str]:
    resolved = Path(path)
    if not resolved.exists():
        return set()
    return {
        str(row[field])
        for row in load_jsonl(resolved)
        if row.get(field) is not None and row.get("status", "completed") == "completed"
    }


def atomic_write_json(path: str | Path, value: Any, *, indent: int = 2) -> None:
    resolved = Path(path)
    resolved.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(value, ensure_ascii=False, indent=indent) + "\n"
    with tempfile.NamedTemporaryFile(
        "w", encoding="utf-8", dir=resolved.parent, delete=False
    ) as handle:
        handle.write(text)
        temporary = Path(handle.name)
    temporary.replace(resolved)


def discover_jsonl(root: str | Path, experiment_directories: Iterable[str]) -> list[Path]:
    resolved = Path(root)
    allowed = set(experiment_directories)
    files = []
    for path in resolved.rglob("*.jsonl"):
        if path.name.endswith(".failures.jsonl"):
            continue
        if any(part in allowed for part in path.parts):
            files.append(path)
    return sorted(files)

