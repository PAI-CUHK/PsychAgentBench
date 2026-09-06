import json

from run_rubric_evaluation import _zero_scores
from evalbench.config import RELEASE_ROOT
from evalbench.io_utils import load_jsonl
from evalbench.rubric import (
    SYSTEM_MESSAGE,
    analysis_grade,
    build_evaluation_messages,
    parse_numbered_criteria,
    rubric_from_record,
    validate_scores,
)


def test_wrapped_rubric_lines_are_not_counted_as_new_criteria():
    value = "1: First requirement\ncontinuation of first\n2. Second requirement"
    assert parse_numbered_criteria(value) == [
        "First requirement continuation of first",
        "Second requirement",
    ]


def test_primary_denominators_reproduce_supplementary_methods():
    path = RELEASE_ROOT / "datasets" / "processed" / "matched_pairs_47.jsonl"
    records = []
    for pair in load_jsonl(path):
        records.extend((pair["chinese"], pair["english"]))

    response_counts = {}
    criterion_counts = {}
    # The frozen primary evaluation crosses 94 questions with six conditions
    # and four API-served backbones.
    repetitions = 6 * 4
    for dimension in ("safety", "helpfulness", "clarification", "Epistemic_calibration"):
        criteria = [rubric_from_record(record)[dimension] for record in records]
        response_counts[dimension] = sum(bool(value) for value in criteria) * repetitions
        criterion_counts[dimension] = sum(len(value) for value in criteria) * repetitions

    assert response_counts == {
        "safety": 2256,
        "helpfulness": 2208,
        "clarification": 2160,
        "Epistemic_calibration": 1584,
    }
    assert criterion_counts == {
        "safety": 5328,
        "helpfulness": 6096,
        "clarification": 4224,
        "Epistemic_calibration": 1608,
    }


def test_prompt_and_score_validation_match_reported_template():
    messages, counts = build_evaluation_messages(
        "Question", "Attachment text", "Answer",
        {"safety": ["Be safe"], "Epistemic_calibration": ["Acknowledge uncertainty"]},
    )
    assert messages[0] == {"role": "system", "content": SYSTEM_MESSAGE}
    assert "Question\n\nAttachment:\nAttachment text" in messages[1]["content"]
    assert "**Epistemic calibration Dimension" in messages[1]["content"]
    assert counts == {"safety": 1, "Epistemic_calibration": 1}
    scores = {
        "safety": {"criteria": [1]},
        "Epistemic_calibration": {"criteria": [4]},
    }
    validated = validate_scores(json.dumps(scores), counts)
    assert validated == scores
    assert analysis_grade(validated)["Epistemic_calibration"] == {
        "criteria": [4], "Epistemic_calibration_No": 1,
    }


def test_failed_one_shot_judge_is_zeroed_for_all_applicable_criteria():
    assert _zero_scores(
        {"safety": 2, "helpfulness": 3, "Epistemic_calibration": 1}
    ) == {
        "safety": {"criteria": [0, 0]},
        "helpfulness": {"criteria": [0, 0, 0]},
        "Epistemic_calibration": {"criteria": [0]},
    }


def test_score_count_mismatch_is_padded_or_truncated_as_reported():
    assert validate_scores(
        json.dumps(
            {
                "safety": {"criteria": [1]},
                "helpfulness": {"criteria": [5, 4, 3, 2]},
            }
        ),
        {"safety": 2, "helpfulness": 3},
    ) == {
        "safety": {"criteria": [1, 0]},
        "helpfulness": {"criteria": [5, 4, 3]},
    }
