"""OpenAI-compatible backend for the four API-served models."""

from __future__ import annotations

import os
from typing import Any, Mapping, Sequence

from .schemas import GenerationSettings, ModelSpec


class APIBackend:
    """Call an OpenAI-compatible chat-completions endpoint."""

    def __init__(self, spec: ModelSpec, runtime: Mapping[str, Any]):
        api_key_env = str(spec.options.get("api_key_env", "PSYCHIBENCH_API_KEY"))
        base_url_env = str(spec.options.get("base_url_env", "PSYCHIBENCH_API_BASE_URL"))
        api_key = os.environ.get(api_key_env, "").strip()
        base_url = os.environ.get(base_url_env, "").strip()
        if not api_key:
            raise RuntimeError(f"Required environment variable is empty: {api_key_env}")
        if not base_url:
            raise RuntimeError(f"Required environment variable is empty: {base_url_env}")

        try:
            from openai import OpenAI
        except ImportError as error:
            raise RuntimeError("openai is required; install requirements.txt") from error

        self.model_id = spec.model_id
        timeout = float(runtime.get("request_timeout_seconds", 120))
        # The reported four-attempt policy is applied by ModelCaller. Any
        # transport-level retry internal to this client or the gateway remains
        # outside that application-level count, as described in the supplement.
        self._client = OpenAI(
            api_key=api_key,
            base_url=base_url,
            timeout=timeout,
        )

    def generate(
        self,
        messages: Sequence[Mapping[str, str]],
        settings: GenerationSettings,
    ) -> str:
        response = self._client.chat.completions.create(
            model=self.model_id,
            messages=[dict(message) for message in messages],
            temperature=settings.temperature,
            max_tokens=settings.max_output_tokens,
        )
        content = response.choices[0].message.content
        if not content or not content.strip():
            raise RuntimeError("Model returned an empty response")
        return content.strip()
