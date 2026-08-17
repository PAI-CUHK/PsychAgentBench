"""Build analysis-ready JSON arrays from criterion-level judge output."""

from __future__ import annotations

from collections import defaultdict
from pathlib import Path
from typing import Any, Mapping

from .io_utils import atomic_write_json, load_jsonl


MODEL_GRADE_FIELDS = {
    "deepseek_v3_2": "deepseekv32_grades",
    "gpt_5_mini": "gpt5mini_grades",
    "gpt_5_1": "gpt51_grades",
    "gemini_3_pro_preview": "gemini_grades",
    "qwen3_4b_instruct_2507": "qwen_grades",
}


def _language(value: str) -> str:
    return "Chinese" if str(value).lower() in {"zh", "cn", "chinese"} else "English"


def _canonical_family(value: str) -> str:
    # Qwen used the same matched questions and six conditions and is retained as
    # the qwen_grades extension in the analysis-ready matched rows.
    return "primary_matched" if value == "qwen_exploratory" else value


def _base_record(row: Mapping[str, Any], family: str) -> dict[str, Any]:
    metadata = row.get("metadata", {})
    base: dict[str, Any] = {
        "No": metadata.get("attachment_index"),
        "language": _language(str(row.get("language", ""))),
        "agent_structure": f"{row['agent_structure']}_agent",
        "URL_info": f"{row['url_budget_condition']}_URL",
        "is_match": 0 if family == "coverage_expansion" else 1,
        "stakeholder": metadata.get("stakeholder", ""),
        "category_domain": metadata.get("category domain", metadata.get("category_domain", "")),
        "Pyschiatry_Category_Name": metadata.get(
            "Pyschiatry Category Name",
            metadata.get("Pyschiatry_Category_Name", ""),
        ),
    }
    if metadata.get("pair_id") is not None:
        base["pair_id"] = metadata["pair_id"]
    if metadata.get("query_id") is not None:
        base["query_id"] = metadata["query_id"]
    if family == "query_variants":
        base["variant_index"] = metadata.get("variant_sequence")
        base["variant_group"] = metadata.get("variant_group", "")
    return base


def _group_key(row: Mapping[str, Any]) -> tuple[Any, ...]:
    metadata = row.get("metadata", {})
    family = _canonical_family(str(row["experiment_family"]))
    identifier = (
        metadata.get("query_id")
        if family == "coverage_expansion"
        else metadata.get("pair_id")
    )
    variant = metadata.get("variant_sequence") if family == "query_variants" else None
    return (
        family,
        identifier,
        row.get("language"),
        variant,
        metadata.get("variant_group") if family == "query_variants" else None,
        row.get("agent_structure"),
        row.get("url_budget_condition"),
    )


def build_analysis_files(scores_path: str | Path, output_root: str | Path) -> dict[str, int]:
    rows = [row for row in load_jsonl(scores_path) if row.get("status") == "completed"]
    grouped: dict[tuple[Any, ...], list[dict[str, Any]]] = defaultdict(list)
    for row in rows:
        grouped[_group_key(row)].append(row)

    families: dict[str, list[dict[str, Any]]] = defaultdict(list)
    # Identifiers and variant indices are numeric in the release datasets; tuple
    # ordering therefore preserves the published sequential IDs (1, 2, ...),
    # rather than lexicographic ordering (1, 10, ...).
    for key in sorted(grouped):
        group = grouped[key]
        family = str(key[0])
        output = _base_record(group[0], family)
        observed_models = set()
        for row in group:
            model_key = str(row["model_key"])
            if model_key in observed_models:
                raise ValueError(f"Duplicate model score in aggregate group: {key}/{model_key}")
            observed_models.add(model_key)
            try:
                grade_field = MODEL_GRADE_FIELDS[model_key]
            except KeyError as error:
                raise ValueError(f"No analysis grade field for model {model_key}") from error
            output[grade_field] = row["grades"]
        families[family].append(output)

    output_root = Path(output_root)
    destinations = {
        "primary_matched": output_root / "matched" / "Complex_grades_summarize.json",
        "coverage_expansion": output_root / "coverage_expansion" / "Complex_unmatched_grades.json",
        "query_variants": output_root / "variants" / "stability_robustness_grades_summarize.json",
    }
    counts = {}
    for family, destination in destinations.items():
        values = families.get(family, [])
        atomic_write_json(destination, values)
        counts[family] = len(values)
    return counts
