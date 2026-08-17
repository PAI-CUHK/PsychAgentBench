from pathlib import Path

from psychibench_experiments.attachment_cache import AttachmentTextCache
from psychibench_experiments.attachments import find_attachment_files
from psychibench_experiments.io_utils import iter_matched_pair_questions, load_records


ROOT = Path(__file__).resolve().parents[1]
DATASETS = ROOT.parent / "datasets"
PAIRS = DATASETS / "processed" / "matched_pairs_47.jsonl"
ATTACHMENTS = DATASETS / "attachment"
CACHE = AttachmentTextCache.from_jsonl(
    DATASETS / "processed" / "attachment_text_120.jsonl"
)


def test_attachment_index_resolves_real_extension():
    paths = find_attachment_files(
        ATTACHMENTS,
        language_directory="cn",
        attachment_index=28,
    )
    assert [path.name for path in paths] == ["28.jpg"]


def test_matched_pairs_expand_to_47_records_per_language():
    records = load_records(PAIRS)
    chinese = list(
        iter_matched_pair_questions(
            records,
            language="chinese",
            attachment_cache=CACHE,
        )
    )
    english = list(
        iter_matched_pair_questions(
            records,
            language="english",
            attachment_cache=CACHE,
        )
    )

    assert len(chinese) == 47
    assert len(english) == 47
    assert {question.language for question in chinese} == {"zh"}
    assert {question.language for question in english} == {"en"}
    assert len({question.question_id for question in chinese + english}) == 94


def test_language_record_contains_attachment_metadata():
    records = load_records(PAIRS)
    question = next(
        question
        for question in iter_matched_pair_questions(
            records,
            language="chinese",
            attachment_cache=CACHE,
        )
        if question.source_record["attachment_index"] == 28
    )

    assert question.source_record["attachment_index"] == 28
    assert question.source_record["attachment_path"] == "datasets/attachment/cn/28.jpg"
    assert question.source_record["attachment"] == question.attachment
    assert question.source_record["attachment"].strip()
