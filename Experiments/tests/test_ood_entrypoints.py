from pathlib import Path

import pytest

from ood.entrypoint import CONDITION_MATRIX, PRESETS, resolve_runs
from ood.inputs import validate_ood_input


ROOT = Path(__file__).resolve().parents[1]
PROCESSED = ROOT.parent / "datasets" / "processed"


def test_both_ood_entrypoints_exist_and_matrix_has_six_conditions():
    assert set(PRESETS) == {"persist", "widesearch"}
    assert (ROOT / "ood" / "run_persist.py").is_file()
    assert (ROOT / "ood" / "run_widesearch.py").is_file()
    assert CONDITION_MATRIX == (
        ("single", "with"),
        ("single", "without"),
        ("two", "with"),
        ("two", "without"),
        ("three", "with"),
        ("three", "without"),
    )


def test_persist_all_conditions_resolves_six_english_cells():
    _, runs = resolve_runs("persist", ["--all-conditions"])
    assert len(runs) == 6
    assert {(run.agentic_workflow, run.url_budget) for run in runs} == set(
        CONDITION_MATRIX
    )
    assert {run.language for run in runs} == {"en"}
    assert all("/EN/05_persist/" in run.output_path.as_posix() for run in runs)


def test_widesearch_all_conditions_resolves_both_language_partitions():
    _, runs = resolve_runs("widesearch", ["--all-conditions"])
    assert len(runs) == 12
    assert {(run.agentic_workflow, run.url_budget) for run in runs} == set(
        CONDITION_MATRIX
    )
    assert {run.language for run in runs} == {"cn", "en"}
    assert sum(run.language == "cn" for run in runs) == 6
    assert sum(run.language == "en" for run in runs) == 6


def test_individual_ood_run_requires_both_condition_axes():
    with pytest.raises(SystemExit, match="Select both"):
        resolve_runs("persist", ["--agent-structure", "single"])


def test_released_ood_inputs_pass_benchmark_specific_validation():
    persist = validate_ood_input("persist", PROCESSED / "persist_1356.jsonl")
    widesearch = validate_ood_input(
        "widesearch", PROCESSED / "widesearch_200.jsonl"
    )
    assert persist["records"] == 1356
    assert persist["languages"] == {"en": 1356}
    assert persist["source_system_prompts_retained_not_injected"] == 200
    assert widesearch == {"records": 200, "languages": {"en": 100, "zh": 100}}


def test_ood_contracts_reject_incomplete_inventories():
    with pytest.raises(ValueError, match="1,356-item"):
        validate_ood_input("persist", PROCESSED / "widesearch_200.jsonl")

    with pytest.raises(ValueError, match="200-item"):
        validate_ood_input("widesearch", PROCESSED / "persist_1356.jsonl")
