import pandas as pd

from evalbench.widesearch import evaluate_instance


def test_exact_widesearch_table_receives_full_scores():
    markdown = """| Name | Value |
|---|---:|
| Alpha | 10 |
| Beta | 20 |
"""
    gold = pd.DataFrame({"Name": ["Alpha", "Beta"], "Value": ["10", "20"]})
    evaluation = {
        "unique_columns": ["Name"],
        "eval_pipeline": {
            "Name": {"metric": ["exact_match"]},
            "Value": {"metric": ["number"]},
        },
    }
    result = evaluate_instance(markdown, gold, evaluation)
    assert result["success"] == 1
    assert result["row_f1"] == 1.0
    assert result["item_f1"] == 1.0


def test_non_table_response_fails_strictly():
    gold = pd.DataFrame({"Name": ["Alpha"]})
    result = evaluate_instance("No table was produced.", gold, {})
    assert result["success"] == 0
    assert result["details"] == "FAIL: cannot parse markdown table"
