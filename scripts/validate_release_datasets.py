#!/usr/bin/env python3
"""Validate the released PsychiBench query datasets and their manifest."""

from __future__ import annotations

import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path


MATCHED_SOURCE_ORDER = [
    1, 2, *range(4, 13), *range(14, 43), 51, 52, 53, 56, 57, 59, 60
]
COVERAGE_DISPLAY_ORDER = [
    *(('zh', number) for number in (43, 44, 45, 46, 47, 48, 49, 50, 54, 55, 58)),
    *(('en', number) for number in (3, 13, 43, 44, 45, 46, 47, 48, 49, 50, 54, 55, 58)),
]
EXCLUDED_METADATA_FIELDS = {"难点", "human_url", "Keypoints list"}
MATCHED_ENGLISH_FIELDS = {
    "attachment_index",
    "prompt",
    "stakeholder_role",
    "task_domain",
    "safety",
    "clarity",
    "epistemic_calibration",
    "helpfulness",
    "psychiatric_category",
}
RUBRIC_FIELDS = {"safety", "clarity", "epistemic_calibration", "helpfulness"}
REMOVED_VARIANT_FIELDS = {"selection_reason", "variant_index", "variant_label"}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--data-dir", type=Path, default=Path("datasets/processed"))
    return parser.parse_args()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def read_jsonl(path: Path) -> list[dict]:
    records = []
    with path.open("r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, start=1):
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError as error:
                raise ValueError(f"Invalid JSON at {path}:{line_number}: {error}") from error
    return records


def main() -> None:
    args = parse_args()
    manifest = json.loads((args.data_dir / "manifest.json").read_text(encoding="utf-8"))
    loaded = {}
    for filename, expected in manifest["outputs"].items():
        path = args.data_dir / filename
        records = read_jsonl(path)
        assert len(records) == expected["records"], filename
        assert sha256(path) == expected["sha256"], filename
        loaded[filename] = records

    matched = loaded["matched_pairs_47.jsonl"]
    assert [record["pair_id"] for record in matched] == list(range(1, 48))
    assert [record["chinese"]["attachment_index"] for record in matched] == MATCHED_SOURCE_ORDER
    assert [record["english"]["attachment_index"] for record in matched] == MATCHED_SOURCE_ORDER
    for record in matched:
        assert "source_no" not in record and "match" not in record
        assert "match_reasoning" not in record
        assert EXCLUDED_METADATA_FIELDS.isdisjoint(record["chinese"])
        assert EXCLUDED_METADATA_FIELDS.isdisjoint(record["english"])
        assert "No" not in record["chinese"] and "No" not in record["english"]
        assert set(record["english"]).issubset(MATCHED_ENGLISH_FIELDS)
        assert {"attachment_index", "prompt", "stakeholder_role", "task_domain", "psychiatric_category"}.issubset(record["english"])
        for field in RUBRIC_FIELDS & set(record["english"]):
            assert not any("\u3400" <= character <= "\u9fff" for character in record["english"][field])

    coverage = loaded["coverage_originals_24.jsonl"]
    assert [record["query_id"] for record in coverage] == list(range(1, 25))
    assert Counter(record["language"] for record in coverage) == {"zh": 11, "en": 13}
    assert [
        (
            record["language"],
            record["chinese" if record["language"] == "zh" else "english"][
                "attachment_index"
            ],
        )
        for record in coverage
    ] == COVERAGE_DISPLAY_ORDER
    for record in coverage:
        assert "source_no" not in record and "compare_match" not in record
        assert "match_reasoning" not in record and "question" not in record
        language_key = "chinese" if record["language"] == "zh" else "english"
        other_language_key = "english" if language_key == "chinese" else "chinese"
        assert language_key in record and other_language_key not in record
        assert "No" not in record[language_key]
        assert EXCLUDED_METADATA_FIELDS.isdisjoint(record[language_key])
        if language_key == "english":
            for field in RUBRIC_FIELDS & set(record[language_key]):
                assert not any(
                    "\u3400" <= character <= "\u9fff"
                    for character in record[language_key][field]
                )

    matched_languages = {
        (record["pair_id"], record[language]["prompt"]): language
        for record in matched
        for language in ("chinese", "english")
    }
    matched_attachment_indices = {
        (record["pair_id"], record[language]["prompt"]): record[language].get(
            "attachment_index", record[language].get("No")
        )
        for record in matched
        for language in ("chinese", "english")
    }
    coverage_languages = {
        (
            record["query_id"],
            record["chinese" if record["language"] == "zh" else "english"][
                "prompt"
            ],
        ): record["language"]
        for record in coverage
    }
    for filename, key, expected_ids, language_lookup in (
        (
            "matched_variants_3290.jsonl",
            "pair_id",
            set(range(1, 48)),
            matched_languages,
        ),
        (
            "coverage_variants_840.jsonl",
            "query_id",
            set(range(1, 25)),
            coverage_languages,
        ),
    ):
        variants = loaded[filename]
        assert {record[key] for record in variants} == expected_ids
        assert all("source_no" not in record and "language" not in record for record in variants)
        assert all(REMOVED_VARIANT_FIELDS.isdisjoint(record) for record in variants)
        if filename == "matched_variants_3290.jsonl":
            assert all(
                record["attachment_index"]
                == matched_attachment_indices[(record["pair_id"], record["original_prompt"])]
                for record in variants
            )
        per_query = Counter(
            (
                record[key],
                language_lookup[(record[key], record["original_prompt"])],
            )
            for record in variants
        )
        assert all(count == 35 for count in per_query.values()), filename
        sequences = Counter(
            (
                record[key],
                language_lookup[(record[key], record["original_prompt"])],
                record["variant_sequence"],
            )
            for record in variants
        )
        assert all(count == 1 for count in sequences.values()), filename
        assert {
            sequence
            for _, _, sequence in sequences
        } == set(range(1, 36)), filename
        assert all(
            record["variant_group"]
            == ("robustness" if record["variant_sequence"] <= 32 else "stability")
            for record in variants
        ), filename
        group_counts = Counter(record["variant_group"] for record in variants)
        query_count = len(per_query)
        assert group_counts == {
            "robustness": query_count * 32,
            "stability": query_count * 3,
        }, filename

    print(
        json.dumps(
            {
                "status": "ok",
                "matched_pairs": len(matched),
                "coverage_language_counts": Counter(
                    record["language"] for record in coverage
                ),
                "pair_id_range": [matched[0]["pair_id"], matched[-1]["pair_id"]],
                "query_id_range": [coverage[0]["query_id"], coverage[-1]["query_id"]],
                "matched_variants": len(loaded["matched_variants_3290.jsonl"]),
                "coverage_variants": len(loaded["coverage_variants_840.jsonl"]),
            },
            ensure_ascii=False,
            indent=2,
        )
    )


if __name__ == "__main__":
    main()
