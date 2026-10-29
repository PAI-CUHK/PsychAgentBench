from pathlib import Path

from psychibench_experiments.config import (
    experiment_matrix,
    generation_settings,
    load_yaml,
    validate_configs,
)


ROOT = Path(__file__).resolve().parents[1]


def test_release_matrix_has_five_models_and_thirty_cells():
    experiments = load_yaml(ROOT / "configs" / "experiments.yaml")
    models = load_yaml(ROOT / "configs" / "models.yaml")
    validate_configs(experiments, models)

    assert len(experiments["matrix"]["models"]) == 5
    assert len(experiment_matrix(experiments)) == 30
    assert set(models["models"]) == {
        "deepseek_v3_2",
        "gpt_5_mini",
        "gpt_5_1",
        "gemini_3_pro_preview",
        "qwen3_4b_instruct_2507",
    }


def test_methods_condition_logic_is_canonical():
    experiments = load_yaml(ROOT / "configs" / "experiments.yaml")
    with_budget = experiments["conditions"]["with"]
    without_budget = experiments["conditions"]["without"]

    assert with_budget["use_search_continuation"] is True
    assert without_budget["use_search_continuation"] is True
    assert with_budget["expose_running_budget"] is True
    assert without_budget["expose_running_budget"] is False
    assert with_budget["use_keyword_generation"] is True
    assert with_budget["use_evidence_sufficiency"] is True
    assert without_budget["use_keyword_generation"] is False
    assert without_budget["use_evidence_sufficiency"] is False


def test_generation_profiles_match_supplementary_table_s1():
    experiments = load_yaml(ROOT / "configs" / "experiments.yaml")
    expected_limits = {
        ("en", "single"): (6000, 8000),
        ("en", "two"): (6000, 8000),
        ("en", "three"): (6000, 8000),
        ("zh", "single"): (4000, 7000),
        ("zh", "two"): (4000, 7000),
        ("zh", "three"): (6000, 8000),
    }
    for (language, structure), (planning_limit, search_limit) in expected_limits.items():
        settings = generation_settings(
            experiments, language=language, agentic_workflow=structure
        )
        assert settings["planning"].max_output_tokens == planning_limit
        assert settings["search_continuation"].max_output_tokens == search_limit
        assert settings["keyword_generation"].max_output_tokens == 100
        assert settings["evidence_sufficiency"].max_output_tokens == 10
        assert settings["summarization"].max_output_tokens == 2000
        assert settings["planning"].temperature == 0.1
        assert settings["search_continuation"].temperature == 0.1
        assert settings["keyword_generation"].temperature == 0.1
        assert settings["evidence_sufficiency"].temperature == 0.1
        assert settings["summarization"].temperature == 0.3


def test_qwen_recovery_profile_changes_only_reported_output_limits():
    experiments = load_yaml(ROOT / "configs" / "experiments.yaml")
    recovery = generation_settings(
        experiments,
        language="en",
        agentic_workflow="single",
        recovery_profile="qwen_single_with",
    )

    assert recovery["planning"].max_output_tokens == 8000
    assert recovery["search_continuation"].max_output_tokens == 5000
    assert recovery["summarization"].max_output_tokens == 6000
    assert recovery["planning"].temperature == 0.1
    assert recovery["summarization"].temperature == 0.3


def test_complexity_budgets_and_retry_policy_match_methods():
    experiments = load_yaml(ROOT / "configs" / "experiments.yaml")
    assert experiments["retrieval"]["url_budget_by_complexity"] == {
        "simple": 100,
        "medium": 150,
        "complex": 200,
    }
    assert experiments["application_retry"]["max_attempts"] == 4


def test_retrieval_config_contains_only_limits_reported_in_methods():
    experiments = load_yaml(ROOT / "configs" / "experiments.yaml")
    retrieval = experiments["retrieval"]

    assert "maximum_planned_rounds" not in retrieval
    assert "openalex_year_from" not in retrieval
    assert retrieval["sufficiency_minimum_characters"] == 500
    assert retrieval["sufficiency_excerpt_characters"] == 8000
    assert retrieval["trip_timeout_seconds"] == 120


def test_environment_template_contains_no_values_or_key_material():
    text = (ROOT / ".env.example").read_text(encoding="utf-8")
    assignments = [line for line in text.splitlines() if line and not line.startswith("#")]
    assert assignments
    assert all(line.endswith("=") for line in assignments)
    assert "sk-" not in text


def test_no_model_declares_an_unreported_reasoning_parameter():
    models = load_yaml(ROOT / "configs" / "models.yaml")["models"]
    assert {model["reasoning_setting"] for model in models.values()} == {
        "not_supplied"
    }


def test_qwen_checkpoint_sampling_settings_match_supplementary_methods():
    qwen = load_yaml(ROOT / "configs" / "models.yaml")["models"][
        "qwen3_4b_instruct_2507"
    ]
    assert qwen["revision"] == "cdbee75"
    assert qwen["input_max_tokens"] == 8192
    assert qwen["checkpoint_top_p"] == 0.8
    assert qwen["checkpoint_top_k"] == 20


def test_model_identifiers_match_the_manuscript():
    models = load_yaml(ROOT / "configs" / "models.yaml")["models"]
    assert {key: value["model_id"] for key, value in models.items()} == {
        "deepseek_v3_2": "deepseek-v3.2",
        "gpt_5_mini": "gpt-5-mini",
        "gpt_5_1": "gpt-5.1",
        "gemini_3_pro_preview": "gemini-3-pro-preview",
        "qwen3_4b_instruct_2507": "Qwen/Qwen3-4B-Instruct-2507",
    }
