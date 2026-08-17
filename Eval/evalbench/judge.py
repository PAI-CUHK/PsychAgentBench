"""OpenAI-compatible judge client with bounded retries."""

from __future__ import annotations

import time
from typing import Any, Mapping, Sequence

from .config import require_api_environment


class JudgeClient:
    def __init__(self, config: Mapping[str, Any]):
        api_key, base_url = require_api_environment(config)
        try:
            from openai import OpenAI
        except ImportError as error:
            raise RuntimeError("openai is required; install Eval/requirements.txt") from error
        api = config.get("api", {})
        timeout = float(api.get("request_timeout_seconds", 120))
        self._backoff = max(0.0, float(api.get("retry_backoff_seconds", 2.0)))
        self._client = OpenAI(api_key=api_key, base_url=base_url, timeout=timeout)

    def generate(
        self,
        messages: Sequence[Mapping[str, str]],
        settings: Mapping[str, Any],
    ) -> str:
        attempts = max(1, int(settings.get("max_attempts", 1)))
        last_error: Exception | None = None
        for attempt in range(1, attempts + 1):
            try:
                response = self._client.chat.completions.create(
                    model=str(settings["model"]),
                    messages=[dict(message) for message in messages],
                    temperature=float(settings.get("temperature", 0.0)),
                    max_tokens=int(settings["max_output_tokens"]),
                )
                content = response.choices[0].message.content
                if not content or not content.strip():
                    raise RuntimeError("Judge returned an empty response")
                return content.strip()
            except Exception as error:
                last_error = error
                if attempt < attempts:
                    time.sleep(self._backoff * (2 ** (attempt - 1)))
        raise RuntimeError(f"Judge call failed after {attempts} attempts: {last_error}") from last_error

