from pathlib import Path
import json

import pytest

from run_experiment import failure_output_path
from psychibench_experiments.io_utils import validate_output_identity


def test_failed_generations_use_a_separate_audit_file():
    output = Path("artifacts/EN/05_persist/gpt_5_mini__two__with.jsonl")
    assert failure_output_path(output) == Path(
        "artifacts/EN/05_persist/gpt_5_mini__two__with.failures.jsonl"
    )


def test_resume_identity_rejects_a_different_language(tmp_path):
    output = tmp_path / "cell.jsonl"
    output.write_text(
        json.dumps(
            {
                "experiment": {
                    "model_key": "gpt_5_mini",
                    "agentic_workflow": "two",
                    "url_budget_condition": "with",
                    "language": "zh",
                }
            }
        )
        + "\n",
        encoding="utf-8",
    )
    with pytest.raises(ValueError, match="different language cell"):
        validate_output_identity(
            output,
            model_key="gpt_5_mini",
            agentic_workflow="two",
            url_budget_condition="with",
            language="english",
        )
