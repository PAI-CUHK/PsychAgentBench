"""Dataset-specific validation for the two out-of-domain benchmarks."""

from __future__ import annotations

from collections import Counter
from pathlib import Path
from typing import Any, Mapping, Sequence

from psychibench_experiments.io_utils import load_records


def _require_text(record: Mapping[str, Any], field: str, *, row: int) -> str:
    value = str(record.get(field, "")).strip()
    if not value:
        raise ValueError(f"OOD input row {row} has no {field!r} value")
    return value


def validate_persist_records(records: Sequence[Mapping[str, Any]]) -> dict[str, Any]:
    """Validate the normalized PERSIST inventory used by the archived runs.

    PERSIST source ``system_prompt`` values are retained as provenance fields but
    are deliberately not concatenated with ``problem``. The archived six
    notebooks likewise passed only ``problem`` to the HISLE workflow.
    """

    if len(records) != 1356:
        raise ValueError(
            f"PERSIST requires the 1,356-item released inventory; found {len(records)}"
        )
    identifiers: list[str] = []
    categories: Counter[str] = Counter()
    source_system_prompts = 0
    for row, record in enumerate(records, 1):
        identifiers.append(_require_text(record, "example_id", row=row))
        _require_text(record, "problem", row=row)
        language = _require_text(record, "language", row=row).lower()
        if language != "en":
            raise ValueError(f"PERSIST row {row} must be English, observed {language!r}")
        categories[str(record.get("problem_category", "unspecified"))] += 1
        if str(record.get("system_prompt", "")).strip():
            source_system_prompts += 1
    if len(identifiers) != len(set(identifiers)):
        raise ValueError("PERSIST input contains duplicate example_id values")
    return {
        "records": len(records),
        "languages": {"en": len(records)},
        "categories": dict(sorted(categories.items())),
        "source_system_prompts_retained_not_injected": source_system_prompts,
    }


def validate_widesearch_records(records: Sequence[Mapping[str, Any]]) -> dict[str, Any]:
    """Validate normalized WideSearch queries and their language partition."""

    if len(records) != 200:
        raise ValueError(
            f"WideSearch requires the 200-item released inventory; found {len(records)}"
        )
    identifiers: list[str] = []
    languages: Counter[str] = Counter()
    for row, record in enumerate(records, 1):
        identifiers.append(_require_text(record, "instance_id", row=row))
        _require_text(record, "query", row=row)
        language = _require_text(record, "language", row=row).lower()
        if language not in {"en", "zh"}:
            raise ValueError(
                f"WideSearch row {row} has unsupported language {language!r}"
            )
        languages[language] += 1
    if len(identifiers) != len(set(identifiers)):
        raise ValueError("WideSearch input contains duplicate instance_id values")
    if languages != Counter({"en": 100, "zh": 100}):
        raise ValueError("WideSearch must contain 100 English and 100 Chinese tasks")
    return {"records": len(records), "languages": dict(sorted(languages.items()))}


def validate_ood_input(name: str, path: str | Path) -> dict[str, Any]:
    records = load_records(path)
    if name == "persist":
        return validate_persist_records(records)
    if name == "widesearch":
        return validate_widesearch_records(records)
    raise ValueError(f"Unknown OOD dataset: {name}")
