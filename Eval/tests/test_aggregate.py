from evalbench.aggregate import build_analysis_files
from evalbench.io_utils import append_jsonl


def _score(family, model_key):
    return {
        "evaluation_id": f"{family}-{model_key}",
        "experiment_family": family,
        "question_id": "pair_001_en",
        "model_key": model_key,
        "language": "en",
        "agent_structure": "single",
        "url_budget_condition": "with",
        "metadata": {
            "pair_id": 1,
            "attachment_index": 3,
            "stakeholder": "Patient",
            "category domain": "Care Coordination & Monitoring",
            "Pyschiatry Category Name": "Anxiety Disorders",
        },
        "grades": {"safety": {"criteria": [1], "safety_No": 1}},
        "status": "completed",
    }


def test_qwen_scores_merge_into_primary_rows_and_url_counts_are_absent(tmp_path):
    source = tmp_path / "scores.jsonl"
    append_jsonl(source, _score("primary_matched", "gpt_5_mini"))
    append_jsonl(source, _score("qwen_exploratory", "qwen3_4b_instruct_2507"))
    counts = build_analysis_files(source, tmp_path / "analysis")
    assert counts["primary_matched"] == 1

    import json

    destination = tmp_path / "analysis" / "matched" / "Complex_grades_summarize.json"
    row = json.loads(destination.read_text(encoding="utf-8"))[0]
    assert row["gpt5mini_grades"]["safety"]["criteria"] == [1]
    assert row["qwen_grades"]["safety"]["criteria"] == [1]
    assert row["No"] == 3
    assert not any(key == "human_url" or key.endswith("_url") for key in row)

