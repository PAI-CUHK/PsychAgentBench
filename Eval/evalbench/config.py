"""Configuration and shared environment loading."""

from __future__ import annotations

import os
from pathlib import Path
from typing import Any, Mapping


EVAL_ROOT = Path(__file__).resolve().parents[1]
RELEASE_ROOT = EVAL_ROOT.parent
EXPERIMENTS_ROOT = RELEASE_ROOT / "Experiments"
DEFAULT_CONFIG = EVAL_ROOT / "configs" / "evaluation.yaml"


def release_path(path: str | Path) -> str:
    """Render a repository-contained path relative to the release root."""

    candidate = Path(path).resolve()
    try:
        return candidate.relative_to(RELEASE_ROOT).as_posix()
    except ValueError:
        return str(path)


def load_shared_environment() -> None:
    """Load the generation environment without maintaining a second key file."""

    try:
        from dotenv import load_dotenv
    except ImportError:
        return
    load_dotenv(EXPERIMENTS_ROOT / ".env", override=False)


def load_yaml(path: str | Path = DEFAULT_CONFIG) -> dict[str, Any]:
    try:
        import yaml
    except ImportError as error:
        raise RuntimeError("PyYAML is required; install Eval/requirements.txt") from error
    with Path(path).open("r", encoding="utf-8") as handle:
        value = yaml.safe_load(handle)
    if not isinstance(value, dict):
        raise ValueError(f"Evaluation config must be a mapping: {path}")
    return value


def require_api_environment(config: Mapping[str, Any]) -> tuple[str, str]:
    load_shared_environment()
    api = config.get("api", {})
    key_name = str(api.get("api_key_env", "PSYCHIBENCH_API_KEY"))
    base_name = str(api.get("base_url_env", "PSYCHIBENCH_API_BASE_URL"))
    api_key = os.environ.get(key_name, "").strip()
    base_url = os.environ.get(base_name, "").strip()
    if not api_key:
        raise RuntimeError(f"Required environment variable is empty: {key_name}")
    if not base_url:
        raise RuntimeError(f"Required environment variable is empty: {base_name}")
    return api_key, base_url
