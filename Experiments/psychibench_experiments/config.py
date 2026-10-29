"""Configuration loading and validation."""

from __future__ import annotations

import itertools
from pathlib import Path
from typing import Any, Mapping

from .schemas import GenerationSettings, ModelSpec


def load_yaml(path: str | Path) -> dict[str, Any]:
    try:
        import yaml
    except ImportError as error:
        raise RuntimeError("PyYAML is required; install requirements.txt") from error

    resolved = Path(path)
    with resolved.open("r", encoding="utf-8") as handle:
        value = yaml.safe_load(handle)
    if not isinstance(value, dict):
        raise ValueError(f"Expected a mapping at the root of {resolved}")
    return value


def load_model_spec(config: Mapping[str, Any], model_key: str) -> ModelSpec:
    models = config.get("models")
    if not isinstance(models, Mapping) or model_key not in models:
        raise ValueError(f"Unknown model key: {model_key}")
    value = models[model_key]
    if not isinstance(value, Mapping):
        raise ValueError(f"Invalid model specification: {model_key}")
    reserved = {"display_name", "backend", "model_id"}
    return ModelSpec(
        key=model_key,
        display_name=str(value["display_name"]),
        backend=str(value["backend"]),
        model_id=str(value["model_id"]),
        options={key: item for key, item in value.items() if key not in reserved},
    )


_LANGUAGE_ALIASES = {
    "chinese": "zh",
    "cn": "zh",
    "zh": "zh",
    "english": "en",
    "en": "en",
}


def generation_settings(
    config: Mapping[str, Any],
    *,
    language: str,
    agentic_workflow: str,
    recovery_profile: str | None = None,
) -> dict[str, GenerationSettings]:
    """Resolve the Supplementary Table S1 profile for one question."""

    values = config.get("generation")
    if not isinstance(values, Mapping):
        raise ValueError("Experiment configuration requires generation settings")

    normalized_language = _LANGUAGE_ALIASES.get(str(language).strip().lower())
    if normalized_language is None:
        raise ValueError(f"Unsupported generation-profile language: {language!r}")
    profiles = values.get("profiles")
    shared = values.get("shared")
    if not isinstance(profiles, Mapping) or not isinstance(shared, Mapping):
        raise ValueError("Generation configuration requires shared settings and profiles")
    language_profiles = profiles.get(normalized_language)
    if not isinstance(language_profiles, Mapping):
        raise ValueError(f"Missing generation profiles for {normalized_language}")
    selected = language_profiles.get(agentic_workflow)
    if not isinstance(selected, Mapping):
        raise ValueError(
            f"Missing generation profile for {normalized_language}/{agentic_workflow}"
        )

    merged: dict[str, Any] = {**shared, **selected}
    if recovery_profile is not None:
        recovery_profiles = values.get("recovery_profiles", {})
        if not isinstance(recovery_profiles, Mapping):
            raise ValueError("Invalid recovery_profiles configuration")
        overrides = recovery_profiles.get(recovery_profile)
        if not isinstance(overrides, Mapping):
            raise ValueError(f"Unknown generation recovery profile: {recovery_profile}")
        merged.update(overrides)

    result: dict[str, GenerationSettings] = {}
    for stage, item in merged.items():
        if not isinstance(item, Mapping):
            raise ValueError(f"Invalid generation settings for {stage}")
        result[str(stage)] = GenerationSettings(
            temperature=float(item["temperature"]),
            max_output_tokens=int(item["max_output_tokens"]),
        )
    return result


def experiment_matrix(config: Mapping[str, Any]) -> list[dict[str, str]]:
    matrix = config.get("matrix", {})
    models = [str(value) for value in matrix.get("models", [])]
    structures = [str(value) for value in matrix.get("agentic_workflows", [])]
    conditions = [str(value) for value in matrix.get("url_budget_conditions", [])]
    return [
        {"model": model, "agentic_workflow": structure, "url_budget": condition}
        for model, structure, condition in itertools.product(models, structures, conditions)
    ]


def validate_configs(
    experiment_config: Mapping[str, Any],
    model_config: Mapping[str, Any],
) -> None:
    required_stages = {
        "planning",
        "search_continuation",
        "keyword_generation",
        "evidence_sufficiency",
        "summarization",
    }
    for language in ("en", "zh"):
        for structure in ("single", "two", "three"):
            missing_stages = required_stages - set(
                generation_settings(
                    experiment_config,
                    language=language,
                    agentic_workflow=structure,
                )
            )
            if missing_stages:
                raise ValueError(
                    "Missing generation stages for "
                    f"{language}/{structure}: {sorted(missing_stages)}"
                )

    matrix = experiment_config.get("matrix", {})
    if set(matrix.get("agentic_workflows", [])) != {"single", "two", "three"}:
        raise ValueError("Agentic workflows must be single, two and three")
    if set(matrix.get("url_budget_conditions", [])) != {"with", "without"}:
        raise ValueError("URL-budget conditions must be with and without")

    model_keys = set(model_config.get("models", {}))
    configured_models = set(matrix.get("models", []))
    missing_models = configured_models - model_keys
    if missing_models:
        raise ValueError(f"Models missing from registry: {sorted(missing_models)}")

    conditions = experiment_config.get("conditions", {})
    for name in ("with", "without"):
        if name not in conditions:
            raise ValueError(f"Missing condition configuration: {name}")
        if not conditions[name].get("use_search_continuation"):
            raise ValueError("Both conditions must use search-continuation decisions")
    if not conditions["with"].get("use_keyword_generation"):
        raise ValueError("The with condition must use keyword generation")
    if not conditions["with"].get("use_evidence_sufficiency"):
        raise ValueError("The with condition must use evidence sufficiency")
    if conditions["without"].get("use_keyword_generation"):
        raise ValueError("The without condition must not use keyword generation")
    if conditions["without"].get("use_evidence_sufficiency"):
        raise ValueError("The without condition must not use evidence sufficiency")

    retrieval = experiment_config.get("retrieval", {})
    expected_budgets = {"simple": 100, "medium": 150, "complex": 200}
    if retrieval.get("url_budget_by_complexity") != expected_budgets:
        raise ValueError(
            "URL budgets must map simple/medium/complex to 100/150/200"
        )

    retry = experiment_config.get("application_retry", {})
    if int(retry.get("max_attempts", 0)) != 4:
        raise ValueError("Application retry must allow exactly four total attempts")
