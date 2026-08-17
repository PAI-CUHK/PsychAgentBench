"""Shared data structures for model calls and retrieval runs."""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from typing import Any, Mapping, Protocol, Sequence


@dataclass(frozen=True)
class GenerationSettings:
    temperature: float
    max_output_tokens: int


@dataclass(frozen=True)
class ModelSpec:
    key: str
    display_name: str
    backend: str
    model_id: str
    options: Mapping[str, Any] = field(default_factory=dict)


class ModelBackend(Protocol):
    model_id: str

    def generate(
        self,
        messages: Sequence[Mapping[str, str]],
        settings: GenerationSettings,
    ) -> str:
        """Generate one model response from chat-style messages."""


@dataclass(frozen=True)
class Question:
    question_id: str
    prompt: str
    language: str = "unspecified"
    attachment: str = ""
    reference_answer: str = ""
    source_record: Mapping[str, Any] = field(default_factory=dict)


@dataclass(frozen=True)
class SearchAction:
    tool_name: str
    query: str
    limit: int
    reasoning: str = ""

    @classmethod
    def from_mapping(cls, value: Mapping[str, Any], default_limit: int = 10) -> "SearchAction":
        raw_limit = value.get("limit", value.get("max_results", default_limit))
        try:
            limit = int(raw_limit)
        except (TypeError, ValueError):
            limit = default_limit
        return cls(
            tool_name=str(value.get("tool_name", "")).strip(),
            query=str(value.get("query", value.get("url", ""))).strip(),
            limit=max(0, limit),
            reasoning=str(value.get("reasoning", "")).strip(),
        )


@dataclass(frozen=True)
class PlanningResult:
    raw: Mapping[str, Any]
    url_budget: int
    planned_rounds: int
    first_action: SearchAction


@dataclass(frozen=True)
class ToolResult:
    status: str
    tool_name: str
    query: str
    requested_limit: int
    allocated_urls: int
    results: Sequence[str] = field(default_factory=tuple)
    error: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class RetrievalResult:
    attempts: Sequence[Mapping[str, Any]]
    total_urls_used: int
    successful_rounds: int
    stop_reason: str


class ModelOutputError(ValueError):
    """Raised when a structured model response cannot be interpreted."""
