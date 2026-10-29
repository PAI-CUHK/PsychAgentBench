import hashlib
import json
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "datasets" / "processed"


def file_sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_jsonl(path: Path):
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()]


def test_manifest_counts_and_hashes():
    manifest = json.loads((DATA / "manifest.json").read_text(encoding="utf-8"))
    for filename, expected in manifest["outputs"].items():
        path = DATA / filename
        assert len(read_jsonl(path)) == expected["records"]
        assert file_sha256(path) == expected["sha256"]


def test_display_id_ranges():
    matched = read_jsonl(DATA / "matched_pairs_47.jsonl")
    coverage = read_jsonl(DATA / "coverage_originals_24.jsonl")
    assert [row["pair_id"] for row in matched] == list(range(1, 48))
    assert [row["query_id"] for row in coverage] == list(range(1, 25))


def test_coverage_original_language_objects():
    coverage = read_jsonl(DATA / "coverage_originals_24.jsonl")
    for record in coverage:
        expected_key = "chinese" if record["language"] == "zh" else "english"
        other_key = "english" if expected_key == "chinese" else "chinese"
        assert "match_reasoning" not in record
        assert "question" not in record
        assert expected_key in record and other_key not in record
        assert "attachment_index" in record[expected_key]
        assert "No" not in record[expected_key]
        if expected_key == "english":
            for field in ("safety", "clarity", "epistemic_calibration", "helpfulness"):
                if field in record[expected_key]:
                    assert not any(
                        "\u3400" <= character <= "\u9fff"
                        for character in record[expected_key][field]
                    )


def test_matched_variant_attachment_indices_follow_language_records():
    pairs = read_jsonl(DATA / "matched_pairs_47.jsonl")
    variants = read_jsonl(DATA / "matched_variants_3290.jsonl")
    attachment_lookup = {
        (pair["pair_id"], pair[language]["prompt"]): pair[language].get(
            "attachment_index", pair[language].get("No")
        )
        for pair in pairs
        for language in ("chinese", "english")
    }
    assert all(
        variant["attachment_index"]
        == attachment_lookup[(variant["pair_id"], variant["original_prompt"])]
        for variant in variants
    )
