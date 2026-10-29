#!/usr/bin/env python3
"""Build the four public PsychiBench query datasets from the source workbook.

The script reads XLSX data directly from its documented OOXML representation,
so dataset preparation has no Excel-specific Python dependency. It never
modifies the source workbook.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import zipfile
from collections import Counter
from pathlib import Path
import xml.etree.ElementTree as ET


MAIN_NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
OFFICE_REL_NS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
PACKAGE_REL_NS = "http://schemas.openxmlformats.org/package/2006/relationships"
NS = {"m": MAIN_NS, "r": OFFICE_REL_NS, "p": PACKAGE_REL_NS}

CN_VARIANT_COLUMNS = [
    *(f"Chinese_prompt_robustness_{index:02d}" for index in range(1, 33)),
    *(f"Chinese_prompt_stability_{index}" for index in range(1, 4)),
]
EN_VARIANT_COLUMNS = [
    *(f"English_prompt_robustness_{index:02d}" for index in range(1, 33)),
    *(f"English_prompt_stability_{index}" for index in range(1, 4)),
]

MATCHED_EXCLUDED_NOS = {3, 13}
EXPECTED_MATCH_COUNTS = {0: 12, 1: 48}
EXPECTED_OUTPUT_COUNTS = {
    "matched_pairs_47.jsonl": 47,
    "coverage_originals_24.jsonl": 24,
    "matched_variants_3290.jsonl": 3290,
    "coverage_variants_840.jsonl": 840,
}
PUBLIC_METADATA_EXCLUDED_FIELDS = {"难点", "human_url", "Keypoints list"}
SOURCE_FIELD_ALIASES = {"stakeholder": "stakeholder_role"}
MATCHED_ENGLISH_FIELDS = (
    "prompt",
    "stakeholder_role",
    "task_domain",
    "safety",
    "clarity",
    "epistemic_calibration",
    "helpfulness",
    "psychiatric_category",
)
RUBRIC_FIELDS = ("safety", "clarity", "epistemic_calibration", "helpfulness")
DEFAULT_ENGLISH_CRITERIA_TRANSLATIONS = Path(__file__).with_name(
    "matched_english_criteria_translations.jsonl"
)
DEFAULT_COVERAGE_ENGLISH_CRITERIA_TRANSLATIONS = Path(__file__).with_name(
    "coverage_english_criteria_translations.jsonl"
)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", type=Path, required=True, help="Source .xlsx workbook")
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument(
        "--english-criteria-translations",
        type=Path,
        default=DEFAULT_ENGLISH_CRITERIA_TRANSLATIONS,
        help="Reviewed English translations for matched-pair rubric criteria.",
    )
    parser.add_argument(
        "--coverage-english-criteria-translations",
        type=Path,
        default=DEFAULT_COVERAGE_ENGLISH_CRITERIA_TRANSLATIONS,
        help="Reviewed English translations for coverage rubric criteria.",
    )
    return parser.parse_args()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def column_number(cell_reference: str) -> int:
    letters = "".join(character for character in cell_reference if character.isalpha())
    result = 0
    for character in letters:
        result = result * 26 + ord(character.upper()) - 64
    return result


def read_cell(cell: ET.Element, shared_strings: list[str]):
    cell_type = cell.attrib.get("t")
    if cell_type == "inlineStr":
        return "".join(text.text or "" for text in cell.findall(".//m:t", NS))

    value = cell.find("m:v", NS)
    if value is None:
        return None
    raw_value = value.text
    if cell_type == "s":
        return shared_strings[int(raw_value)]
    if cell_type == "b":
        return raw_value == "1"

    try:
        numeric_value = float(raw_value)
        return int(numeric_value) if numeric_value.is_integer() else numeric_value
    except (TypeError, ValueError):
        return raw_value


def load_workbook_rows(path: Path) -> dict[str, list[dict]]:
    with zipfile.ZipFile(path) as archive:
        shared_strings: list[str] = []
        if "xl/sharedStrings.xml" in archive.namelist():
            root = ET.fromstring(archive.read("xl/sharedStrings.xml"))
            for string_item in root.findall("m:si", NS):
                shared_strings.append(
                    "".join(text.text or "" for text in string_item.findall(".//m:t", NS))
                )

        workbook = ET.fromstring(archive.read("xl/workbook.xml"))
        relationships = ET.fromstring(archive.read("xl/_rels/workbook.xml.rels"))
        relationship_targets = {
            relationship.attrib["Id"]: relationship.attrib["Target"]
            for relationship in relationships.findall("p:Relationship", NS)
        }

        result: dict[str, list[dict]] = {}
        for sheet in workbook.findall("m:sheets/m:sheet", NS):
            sheet_name = sheet.attrib["name"]
            relationship_id = sheet.attrib[f"{{{OFFICE_REL_NS}}}id"]
            target = relationship_targets[relationship_id]
            if not target.startswith("xl/"):
                target = "xl/" + target.lstrip("/")

            sheet_root = ET.fromstring(archive.read(target))
            matrix: list[list] = []
            for row in sheet_root.findall("m:sheetData/m:row", NS):
                cells = {
                    column_number(cell.attrib["r"]): read_cell(cell, shared_strings)
                    for cell in row.findall("m:c", NS)
                }
                if cells:
                    matrix.append([cells.get(index) for index in range(1, max(cells) + 1)])

            if not matrix:
                result[sheet_name] = []
                continue
            headers = matrix[0]
            if len(headers) != len(set(headers)):
                raise ValueError(f"Duplicate headers detected in sheet {sheet_name!r}")
            result[sheet_name] = [
                {
                    header: row[index] if index < len(row) else None
                    for index, header in enumerate(headers)
                }
                for row in matrix[1:]
            ]
        return result


def normalize_record(record: dict) -> dict:
    """Drop blank cells and map legacy workbook headers to the release schema."""
    result = {}
    for key, value in record.items():
        if value is None:
            continue
        canonical_key = SOURCE_FIELD_ALIASES.get(key, key)
        if canonical_key in result:
            raise ValueError(f"Duplicate canonical field after normalization: {canonical_key}")
        result[canonical_key] = value
    return result


def public_question_record(record: dict) -> dict:
    return {
        key: value
        for key, value in record.items()
        if key not in PUBLIC_METADATA_EXCLUDED_FIELDS
    }


def matched_chinese_record(record: dict) -> dict:
    result = public_question_record(record)
    result["attachment_index"] = result.pop("No")
    return {"attachment_index": result.pop("attachment_index"), **result}


def criterion_numbers(text: str) -> list[int]:
    return [
        int(match.group(1))
        for match in re.finditer(r"(?m)^\s*(\d+):", text)
    ]


def load_english_criteria_translations(path: Path) -> dict[int, dict]:
    translations: dict[int, dict] = {}
    with path.open("r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, start=1):
            record = json.loads(line)
            number = int(record["attachment_index"])
            if number in translations:
                raise ValueError(
                    f"Duplicate attachment_index={number} in {path}:{line_number}"
                )
            unexpected = set(record) - {"attachment_index", *RUBRIC_FIELDS}
            if unexpected:
                raise ValueError(
                    f"Unexpected translation fields at {path}:{line_number}: {unexpected}"
                )
            translations[number] = record
    return translations


def matched_english_record(record: dict, translation: dict) -> dict:
    """Keep public English fields and replace rubric text with English."""
    number = int(record["No"])
    if int(translation["attachment_index"]) != number:
        raise ValueError(f"Translation index mismatch at attachment_index={number}")
    result = {}
    for field in MATCHED_ENGLISH_FIELDS:
        if field not in RUBRIC_FIELDS:
            if record.get(field) is not None:
                result[field] = record[field]
            continue
        source = record.get(field)
        translated = translation.get(field)
        if (source is None) != (translated is None):
            raise ValueError(
                f"Translation field presence mismatch at attachment_index={number}, {field}"
            )
        if source is None:
            continue
        if criterion_numbers(source) != criterion_numbers(translated):
            raise ValueError(
                f"Criterion-number mismatch at attachment_index={number}, {field}"
            )
        if re.search(r"[\u3400-\u9fff]", translated):
            raise ValueError(
                f"Chinese text remains at attachment_index={number}, {field}"
            )
        result[field] = translated
    return {"attachment_index": number, **result}


def index_by_no(rows: list[dict], sheet_name: str) -> dict[int, dict]:
    indexed: dict[int, dict] = {}
    for row in rows:
        number = int(row["No"])
        if number in indexed:
            raise ValueError(f"Duplicate No={number} in {sheet_name}")
        indexed[number] = normalize_record(row)
    if sorted(indexed) != list(range(1, 61)):
        raise ValueError(f"{sheet_name} must contain exactly No=1..60")
    return indexed


def variant_metadata(label: str) -> tuple[str, int]:
    match = re.search(r"_(robustness|stability)_(\d+)$", label)
    if not match:
        raise ValueError(f"Unexpected variant label: {label}")
    return match.group(1), int(match.group(2))


def build_outputs(
    sheets: dict[str, list[dict]],
    matched_english_criteria_translations: dict[int, dict],
    coverage_english_criteria_translations: dict[int, dict],
) -> dict[str, list[dict]]:
    required_sheets = {"Chinese", "English", "compare"}
    if set(sheets) != required_sheets:
        raise ValueError(f"Expected sheets {sorted(required_sheets)}, found {sorted(sheets)}")

    chinese = index_by_no(sheets["Chinese"], "Chinese")
    english = index_by_no(sheets["English"], "English")
    compare = index_by_no(sheets["compare"], "compare")

    match_counts = Counter(int(row["match"]) for row in compare.values())
    if dict(match_counts) != EXPECTED_MATCH_COUNTS:
        raise ValueError(f"Unexpected match counts: {dict(match_counts)}")

    for number, row in compare.items():
        if row["Chinese_prompt"] != chinese[number]["prompt"]:
            raise ValueError(f"Chinese prompt mismatch at No={number}")
        if row["English_prompt"] != english[number]["prompt"]:
            raise ValueError(f"English prompt mismatch at No={number}")
        for label in CN_VARIANT_COLUMNS + EN_VARIANT_COLUMNS:
            value = row.get(label)
            if not isinstance(value, str) or not value.strip():
                raise ValueError(f"Missing {label} at No={number}")

    matched_numbers = [
        number
        for number, row in compare.items()
        if int(row["match"]) == 1 and number not in MATCHED_EXCLUDED_NOS
    ]
    if len(matched_numbers) != 47:
        raise ValueError(f"Expected 47 matched pairs, found {len(matched_numbers)}")
    if set(matched_english_criteria_translations) != set(matched_numbers):
        raise ValueError(
            "English criteria translations must match the 47 selected source numbers"
        )

    matched_pairs: list[dict] = []
    matched_variants: list[dict] = []
    for display_pair_id, number in enumerate(matched_numbers, start=1):
        compare_row = compare[number]
        matched_pairs.append(
            {
                "pair_id": display_pair_id,
                "chinese": matched_chinese_record(chinese[number]),
                "english": matched_english_record(
                    english[number], matched_english_criteria_translations[number]
                ),
            }
        )
        for language, original, labels in (
            ("zh", chinese[number], CN_VARIANT_COLUMNS),
            ("en", english[number], EN_VARIANT_COLUMNS),
        ):
            for sequence, label in enumerate(labels, start=1):
                group, _ = variant_metadata(label)
                matched_variants.append(
                    {
                        "pair_id": display_pair_id,
                        "attachment_index": int(original["No"]),
                        "variant_sequence": sequence,
                        "variant_group": group,
                        "original_prompt": original["prompt"],
                        "variant_prompt": compare_row[label].strip(),
                    }
                )

    coverage_specs: list[tuple[str, int, str]] = []
    for number, row in compare.items():
        if int(row["match"]) == 0 and number != 13:
            coverage_specs.append(("zh", number, "compare_match_0"))
        if int(row["match"]) == 0:
            coverage_specs.append(("en", number, "compare_match_0"))
    coverage_specs.append(("en", 3, "excluded_from_matched_pair"))
    language_order = {"zh": 0, "en": 1}
    coverage_specs.sort(key=lambda item: (language_order[item[0]], item[1]))

    if len(coverage_specs) != 24 or len(set((lang, no) for lang, no, _ in coverage_specs)) != 24:
        raise ValueError("Coverage selection must contain 24 unique language-question records")
    if ("en", 3, "excluded_from_matched_pair") not in coverage_specs:
        raise ValueError("Coverage selection must include EN=3")
    if not any(language == "en" and number == 13 for language, number, _ in coverage_specs):
        raise ValueError("Coverage selection must include EN=13")
    coverage_english_numbers = {
        number for language, number, _ in coverage_specs if language == "en"
    }
    if set(coverage_english_criteria_translations) != coverage_english_numbers:
        raise ValueError(
            "Coverage English criteria translations must match the 13 selected source numbers"
        )

    coverage_originals: list[dict] = []
    coverage_variants: list[dict] = []
    for display_query_id, (language, number, selection_reason) in enumerate(
        coverage_specs, start=1
    ):
        original = chinese[number] if language == "zh" else english[number]
        labels = CN_VARIANT_COLUMNS if language == "zh" else EN_VARIANT_COLUMNS
        language_key = "chinese" if language == "zh" else "english"
        public_original = (
            matched_chinese_record(original)
            if language == "zh"
            else matched_english_record(
                original, coverage_english_criteria_translations[number]
            )
        )
        coverage_originals.append(
            {
                "query_id": display_query_id,
                "language": language,
                "selection_reason": selection_reason,
                language_key: public_original,
            }
        )
        for sequence, label in enumerate(labels, start=1):
            group, _ = variant_metadata(label)
            coverage_variants.append(
                {
                    "query_id": display_query_id,
                    "variant_sequence": sequence,
                    "variant_group": group,
                    "original_prompt": original["prompt"],
                    "variant_prompt": compare[number][label].strip(),
                }
            )

    return {
        "matched_pairs_47.jsonl": matched_pairs,
        "coverage_originals_24.jsonl": coverage_originals,
        "matched_variants_3290.jsonl": matched_variants,
        "coverage_variants_840.jsonl": coverage_variants,
    }


def write_jsonl(path: Path, records: list[dict]) -> None:
    with path.open("w", encoding="utf-8", newline="\n") as handle:
        for record in records:
            handle.write(json.dumps(record, ensure_ascii=False, sort_keys=False) + "\n")


def main() -> None:
    args = parse_args()
    if not args.input.is_file() or args.input.suffix.lower() != ".xlsx":
        raise FileNotFoundError(f"Input workbook not found: {args.input}")

    sheets = load_workbook_rows(args.input)
    english_criteria_translations = load_english_criteria_translations(
        args.english_criteria_translations
    )
    coverage_english_criteria_translations = load_english_criteria_translations(
        args.coverage_english_criteria_translations
    )
    outputs = build_outputs(
        sheets,
        english_criteria_translations,
        coverage_english_criteria_translations,
    )
    args.output_dir.mkdir(parents=True, exist_ok=True)

    manifest_outputs = {}
    for filename, records in outputs.items():
        expected = EXPECTED_OUTPUT_COUNTS[filename]
        if len(records) != expected:
            raise ValueError(f"{filename}: expected {expected} records, found {len(records)}")
        output_path = args.output_dir / filename
        write_jsonl(output_path, records)
        manifest_outputs[filename] = {
            "records": len(records),
            "sha256": sha256(output_path),
        }

    manifest = {
        "schema_version": "1.5",
        "source": {
            "filename": args.input.name,
            "sha256": sha256(args.input),
            "matched_english_criteria_translations": {
                "filename": args.english_criteria_translations.name,
                "sha256": sha256(args.english_criteria_translations),
            },
            "coverage_english_criteria_translations": {
                "filename": args.coverage_english_criteria_translations.name,
                "sha256": sha256(args.coverage_english_criteria_translations),
            },
            "sheets": {name: len(rows) for name, rows in sheets.items()},
        },
        "selection_rules": {
            "matched_pairs": "compare.match == 1, excluding source No. 3; pair_id is the sequential 1-47 display ID used in Supplementary Figure S15",
            "coverage_originals": "Chinese match == 0 excluding CN=13, followed by English match == 0 plus EN=3; query_id is the sequential 1-24 display ID; match_reasoning is omitted; question is named chinese or english according to language and uses attachment_index; all English rubric criteria use reviewed English translations",
            "variants": "32 robustness variants plus 3 stability variants per selected language-question",
            "variant_identifier": "variant_sequence is globally unique within each language-question (1-35); variant_index and variant_label are omitted",
            "matched_variant_attachment_index": "attachment_index is copied from the corresponding Chinese or English matched-pair record identified by pair_id and original_prompt",
            "matched_pairs_metadata": "match_reasoning is omitted; Chinese and English records use attachment_index; English records are looked up by source No and use reviewed English translations for all rubric criteria",
            "excluded_public_fields": sorted(PUBLIC_METADATA_EXCLUDED_FIELDS),
        },
        "outputs": manifest_outputs,
    }
    manifest_path = args.output_dir / "manifest.json"
    manifest_path.write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    print(json.dumps(manifest, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
