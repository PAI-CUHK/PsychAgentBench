"""Construct a model backend from the public model registry."""

from __future__ import annotations

from typing import Any, Mapping

from .api_backend import APIBackend
from .qwen_backend import QwenBackend
from .schemas import ModelBackend, ModelSpec


def build_model_backend(
    spec: ModelSpec,
    model_config: Mapping[str, Any],
) -> ModelBackend:
    runtime = model_config.get("runtime", {})
    if spec.backend == "openai_compatible":
        return APIBackend(spec, runtime.get("api", {}))
    if spec.backend == "huggingface":
        return QwenBackend(spec, runtime.get("qwen", {}))
    raise ValueError(f"Unsupported model backend: {spec.backend}")

