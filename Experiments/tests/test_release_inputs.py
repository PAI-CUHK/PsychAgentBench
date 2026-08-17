from collections import Counter
from pathlib import Path

from psychibench_experiments.attachment_cache import AttachmentTextCache
from psychibench_experiments.io_utils import (
    iter_input_questions,
    load_records,
    validate_paper_input_contract,
    validate_selected_question_count,
)


ROOT = Path(__file__).resolve().parents[1]
RELEASE_ROOT = ROOT.parent
PROCESSED = RELEASE_ROOT / "datasets" / "processed"
ATTACHMENTS = RELEASE_ROOT / "datasets" / "attachment"


def test_attachment_text_cache_has_120_complete_entries():
    cache = AttachmentTextCache.from_jsonl(PROCESSED / "attachment_text_120.jsonl")
    cache.validate_release_inventory()
    assert len(cache) == 120
    for language in ("zh", "en"):
        for attachment_index in range(1, 61):
            record = cache.resolve(language, attachment_index)
            assert record.attachment.strip()
            assert (RELEASE_ROOT / record.attachment_path).is_file()


def test_release_dataset_adapters_return_expected_language_counts():
    cache = AttachmentTextCache.from_jsonl(PROCESSED / "attachment_text_120.jsonl")
    pairs = load_records(PROCESSED / "matched_pairs_47.jsonl")
    validate_paper_input_contract(pairs, "matched-pairs")

    matched_counts = {}
    for language in ("chinese", "english"):
        matched_counts[language] = len(
            list(
                iter_input_questions(
                    pairs,
                    input_format="matched-pairs",
                    language=language,
                    attachment_cache=cache,
                )
            )
        )
    assert matched_counts == {"chinese": 47, "english": 47}

    coverage = load_records(PROCESSED / "coverage_originals_24.jsonl")
    validate_paper_input_contract(coverage, "coverage-originals")
    coverage_counts = {
        language: len(
            list(
                iter_input_questions(
                    coverage,
                    input_format="coverage-originals",
                    language=language,
                    attachment_cache=cache,
                )
            )
        )
        for language in ("chinese", "english")
    }
    assert coverage_counts == {"chinese": 11, "english": 13}

    variants = load_records(PROCESSED / "matched_variants_3290.jsonl")
    validate_paper_input_contract(variants, "matched-variants")
    variant_counts = {
        language: len(
            list(
                iter_input_questions(
                    variants,
                    input_format="matched-variants",
                    language=language,
                    attachment_cache=cache,
                    matched_pairs=pairs,
                )
            )
        )
        for language in ("chinese", "english")
    }
    assert variant_counts == {"chinese": 1645, "english": 1645}

    english_variants = list(
        iter_input_questions(
            variants,
            input_format="matched-variants",
            language="english",
            attachment_cache=cache,
            matched_pairs=pairs,
        )
    )
    validate_selected_question_count(
        english_variants, "matched-variants", "english"
    )
    assert {
        question.source_record["query_family"] for question in english_variants
    } == {"personality_conditioned", "paraphrase"}


def test_external_benchmark_inventories_are_complete():
    persist = load_records(PROCESSED / "persist_1356.jsonl")
    assert len(persist) == 1356
    assert len({record["example_id"] for record in persist}) == 1356
    assert {record["language"] for record in persist} == {"en"}

    widesearch = load_records(PROCESSED / "widesearch_200.jsonl")
    assert len(widesearch) == 200
    assert len({record["instance_id"] for record in widesearch}) == 200
    assert Counter(record["language"] for record in widesearch) == {
        "en": 100,
        "zh": 100,
    }
