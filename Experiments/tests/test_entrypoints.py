from pathlib import Path

from experiment_entrypoint import API_MODELS, PRESETS, _canonical_output, run_preset


ROOT = Path(__file__).resolve().parents[1]


def test_four_main_experiment_entrypoints_exist():
    expected = {
        "primary_matched": "run_primary_matched.py",
        "coverage_expansion": "run_coverage_expansion.py",
        "qwen_exploratory": "run_qwen_exploratory.py",
        "query_variants": "run_query_variants.py",
    }
    assert set(PRESETS) == set(expected)
    assert all((ROOT / script).is_file() for script in expected.values())


def test_primary_and_coverage_use_only_the_four_api_models():
    assert PRESETS["primary_matched"].models == API_MODELS
    assert PRESETS["coverage_expansion"].models == API_MODELS
    assert "qwen3_4b_instruct_2507" not in API_MODELS


def test_canonical_outputs_are_routed_by_language_and_experiment():
    output = _canonical_output(
        PRESETS["query_variants"],
        language="cn",
        model="gpt_5_mini",
        agentic_workflow="three",
        url_budget="without",
    )
    assert output == (
        ROOT
        / "artifacts"
        / "CN"
        / "04_query_variants"
        / "gpt_5_mini__three__without.jsonl"
    )


def test_qwen_recovery_plan_is_pinned_to_twenty_pending_items(capsys):
    result = run_preset(
        "qwen_exploratory",
        [
            "--agent-structure",
            "single",
            "--url-budget",
            "with",
            "--language",
            "en",
            "--recovery-profile",
            "qwen_single_with",
            "--show-plan",
        ],
    )
    assert result == 0
    plan = capsys.readouterr().out
    assert '"limit": 20' in plan
