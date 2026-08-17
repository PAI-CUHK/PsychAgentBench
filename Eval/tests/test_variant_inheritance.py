from pathlib import Path

from run_rubric_evaluation import _evaluation_record


def test_variant_inherits_parent_rubric_and_metadata():
    record = {
        "question_id": "pair_001_en_variant_01",
        "pair_id": 1,
        "language": "en",
        "variant_prompt": "Variant question",
        "variant_sequence": 1,
        "variant_group": "robustness",
        "attachment_index": 3,
        "attachment": "attachment text",
        "final_answer": "answer",
        "experiment": {
            "model_key": "gpt_5_mini",
            "agent_structure": "single",
            "url_budget_condition": "with",
        },
    }
    parent = {
        (1, "en"): {
            "safety": "1: Do no harm",
            "stakeholder": "Patient",
            "category domain": "Care Coordination & Monitoring",
            "Pyschiatry Category Name": "Anxiety Disorders",
        }
    }
    output, _, counts = _evaluation_record(
        Path("source.jsonl"),
        Path("EN/04_query_variants/source.jsonl"),
        "query_variants",
        record,
        parent,
    )
    assert counts == {"safety": 1}
    assert output["metadata"]["stakeholder"] == "Patient"
    assert output["metadata"]["variant_sequence"] == 1

