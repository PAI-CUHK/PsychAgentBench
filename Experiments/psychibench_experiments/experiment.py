"""Unified implementation of the six agent-structure x URL-budget conditions."""

from __future__ import annotations

import json
import re
import time
from dataclasses import asdict
from typing import Any, Callable, Mapping, Sequence, TypeVar

from . import prompts
from .schemas import (
    GenerationSettings,
    ModelBackend,
    ModelOutputError,
    PlanningResult,
    Question,
    RetrievalResult,
    SearchAction,
)
from .tool_calls import FULL_TEXT_TOOLS, ToolExecutor


T = TypeVar("T")


class ApplicationCallError(RuntimeError):
    """Raised after all application-level attempts for one call have failed."""


class ModelCaller:
    """Apply one auditable retry policy to API and local-model calls."""

    def __init__(
        self,
        backend: ModelBackend,
        *,
        max_attempts: int,
        retry_backoff_seconds: float,
    ):
        self._backend = backend
        self._max_attempts = max(1, max_attempts)
        self._backoff = max(0.0, retry_backoff_seconds)
        self.retry_events: list[dict[str, Any]] = []

    def generate(
        self,
        messages: Sequence[Mapping[str, str]],
        settings: GenerationSettings,
        *,
        call_name: str,
        parser: Callable[[str], T] | None = None,
    ) -> str | T:
        last_error: Exception | None = None
        for attempt in range(1, self._max_attempts + 1):
            try:
                text = self._backend.generate(messages, settings)
                return parser(text) if parser is not None else text
            except Exception as error:
                last_error = error
                self.retry_events.append(
                    {
                        "call": call_name,
                        "attempt": attempt,
                        "error": f"{type(error).__name__}: {error}",
                    }
                )
                if attempt < self._max_attempts and self._backoff:
                    time.sleep(self._backoff * (2 ** (attempt - 1)))
        raise ApplicationCallError(
            f"{call_name} failed after {self._max_attempts} attempts: {last_error}"
        ) from last_error


def parse_json_object(text: str) -> dict[str, Any]:
    cleaned = text.strip()
    if cleaned.startswith("```"):
        cleaned = re.sub(r"^```(?:json)?\s*", "", cleaned, flags=re.IGNORECASE)
        cleaned = re.sub(r"\s*```$", "", cleaned)
    try:
        value = json.loads(cleaned)
    except json.JSONDecodeError:
        start = cleaned.find("{")
        if start < 0:
            raise ModelOutputError("Structured model response contains no JSON object")
        try:
            value, _ = json.JSONDecoder().raw_decode(cleaned[start:])
        except json.JSONDecodeError as error:
            raise ModelOutputError(f"Could not parse structured model response: {error}") from error
    if not isinstance(value, dict):
        raise ModelOutputError("Structured model response must be a JSON object")
    return value


def _required_positive_int(value: Any, field_name: str) -> int:
    if isinstance(value, str):
        stripped = value.strip()
        if not re.fullmatch(r"\d+", stripped):
            raise ModelOutputError(f"{field_name} must be a positive integer")
        value = stripped
    try:
        parsed = int(value)
    except (TypeError, ValueError) as error:
        raise ModelOutputError(f"{field_name} must be a positive integer") from error
    if parsed < 1:
        raise ModelOutputError(f"{field_name} must be a positive integer")
    return parsed


def _as_bool(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    return str(value).strip().lower() in {"true", "yes", "1", "continue"}


def _required_bool(value: Any, field_name: str) -> bool:
    if isinstance(value, bool):
        return value
    normalized = str(value).strip().lower()
    if normalized in {"true", "yes", "1", "continue"}:
        return True
    if normalized in {"false", "no", "0", "stop"}:
        return False
    raise ModelOutputError(f"{field_name} must be a boolean")


def _history_text(attempts: Sequence[Mapping[str, Any]]) -> str:
    if not attempts:
        return "No searches completed"
    sections = []
    for attempt in attempts:
        tool_result = attempt["tool_result"]
        results = tool_result.get("results", [])
        content = "\n\n".join(str(value) for value in results) if results else "No results"
        sections.append(
            f"Round {attempt['round']} | {tool_result['tool_name']} | "
            f"query: {tool_result['query']} | status: {tool_result['status']}\n{content}"
        )
    return "\n\n".join(sections)


class PlanningStage:
    def __init__(
        self,
        caller: ModelCaller,
        settings: GenerationSettings,
        tools_info: str,
        retrieval_config: Mapping[str, Any],
    ):
        self._caller = caller
        self._settings = settings
        self._tools_info = tools_info
        self._retrieval_config = retrieval_config

    def run(self, question: Question) -> PlanningResult:
        def parse_plan(response: str) -> PlanningResult:
            value = parse_json_object(response)
            complexity = str(value.get("reasoning_complexity", "")).strip().lower()
            budgets = self._retrieval_config.get("url_budget_by_complexity", {})
            if complexity not in budgets:
                raise ModelOutputError(
                    "Planning response must classify reasoning_complexity as "
                    "simple, medium or complex"
                )
            budget = int(budgets[complexity])
            reported_budget = _required_positive_int(
                value.get("url_budget"), "url_budget"
            )
            rounds = _required_positive_int(
                value.get("planned_rounds"), "planned_rounds"
            )
            first_round = value.get("first_round")
            if not isinstance(first_round, Mapping):
                raise ModelOutputError("Planning response is missing first_round")
            action = SearchAction.from_mapping(
                first_round,
                int(self._retrieval_config.get("default_per_call_limit", 10)),
            )
            if not action.tool_name or not action.query:
                raise ModelOutputError("Planning response contains an incomplete first search")
            if "limit" not in first_round and "max_results" not in first_round:
                raise ModelOutputError("Planning first_round is missing its URL limit")
            _required_positive_int(action.limit, "first_round.limit")
            normalized = dict(value)
            normalized["url_budget"] = budget
            if reported_budget != budget:
                normalized["model_reported_url_budget"] = reported_budget
            return PlanningResult(
                raw=normalized,
                url_budget=budget,
                planned_rounds=rounds,
                first_action=action,
            )

        result = self._caller.generate(
            prompts.planning_messages(question, self._tools_info),
            self._settings,
            call_name="planning",
            parser=parse_plan,
        )
        assert isinstance(result, PlanningResult)
        return result


class RetrievalStage:
    def __init__(
        self,
        caller: ModelCaller,
        settings: Mapping[str, GenerationSettings],
        tool_executor: ToolExecutor,
        retrieval_config: Mapping[str, Any],
        condition: Mapping[str, Any],
        retry_config: Mapping[str, Any],
    ):
        self._caller = caller
        self._settings = settings
        self._tools = tool_executor
        self._retrieval_config = retrieval_config
        self._condition = condition
        self._max_attempts = max(1, int(retry_config.get("max_attempts", 4)))
        self._backoff = max(
            0.0, float(retry_config.get("retry_backoff_seconds", 2.0))
        )

    def _execute_tool(self, action: SearchAction) -> tuple[Any, list[dict[str, Any]]]:
        retry_history: list[dict[str, Any]] = []
        result = None
        for attempt in range(1, self._max_attempts + 1):
            result = self._tools.execute(action)
            if result.status != "failed":
                return result, retry_history
            retry_history.append(
                {
                    "attempt": attempt,
                    "error": result.error or "Tool execution failed",
                }
            )
            if attempt < self._max_attempts and self._backoff:
                time.sleep(self._backoff * (2 ** (attempt - 1)))
        assert result is not None
        return result, retry_history

    def run(
        self,
        question: Question,
        plan: PlanningResult,
    ) -> RetrievalResult:
        planned_rounds = plan.planned_rounds
        attempts: list[dict[str, Any]] = []
        used_tools: list[str] = []
        total_urls_used = 0
        successful_rounds = 0
        action = plan.first_action
        stop_reason = "planned_rounds_completed"

        for round_num in range(1, planned_rounds + 1):
            remaining = max(0, plan.url_budget - total_urls_used)
            if action.tool_name not in FULL_TEXT_TOOLS and remaining <= 0:
                stop_reason = "url_budget_exhausted"
                break
            if action.tool_name not in FULL_TEXT_TOOLS:
                action = SearchAction(
                    tool_name=action.tool_name,
                    query=action.query,
                    limit=min(action.limit, remaining),
                    reasoning=action.reasoning,
                )

            if self._condition.get("use_keyword_generation"):
                def parse_keyword(response: str) -> str:
                    refined = response.strip().strip('"').strip("'")
                    if not refined:
                        raise ModelOutputError("Keyword generation returned an empty query")
                    return refined

                try:
                    refined_query = self._caller.generate(
                        prompts.keyword_messages(question, action, _history_text(attempts)),
                        self._settings["keyword_generation"],
                        call_name=f"keyword_generation_round_{round_num}",
                        parser=parse_keyword,
                    )
                    assert isinstance(refined_query, str)
                    action = SearchAction(
                        tool_name=action.tool_name,
                        query=refined_query,
                        limit=action.limit,
                        reasoning=action.reasoning,
                    )
                except ApplicationCallError:
                    # Preserve the planned/continued query if refinement fails.
                    pass

            tool_result, tool_retry_history = self._execute_tool(action)
            total_urls_used += tool_result.allocated_urls
            if tool_result.status == "success":
                successful_rounds += 1
            attempt: dict[str, Any] = {
                "round": round_num,
                "action": asdict(action),
                "tool_result": tool_result.to_dict(),
            }
            if tool_retry_history:
                attempt["tool_retry_history"] = tool_retry_history
            attempts.append(attempt)
            used_tools.append(action.tool_name)

            if round_num >= planned_rounds:
                stop_reason = "planned_rounds_completed"
                break
            if total_urls_used >= plan.url_budget:
                stop_reason = "url_budget_exhausted"
                break

            history = _history_text(attempts)
            if self._condition.get("use_evidence_sufficiency"):
                minimum = int(
                    self._retrieval_config.get("sufficiency_minimum_characters", 500)
                )
                if successful_rounds and len(history) >= minimum:
                    excerpt_size = int(
                        self._retrieval_config.get("sufficiency_excerpt_characters", 8000)
                    )
                    def parse_sufficiency(response: str) -> str:
                        decision = response.strip().lower()
                        if decision.startswith("sufficient"):
                            return "sufficient"
                        if decision.startswith("insufficient"):
                            return "insufficient"
                        raise ModelOutputError(
                            "Evidence-sufficiency response must be sufficient or insufficient"
                        )

                    try:
                        sufficiency = self._caller.generate(
                            prompts.sufficiency_messages(question, history[:excerpt_size]),
                            self._settings["evidence_sufficiency"],
                            call_name=f"evidence_sufficiency_round_{round_num}",
                            parser=parse_sufficiency,
                        )
                    except ApplicationCallError as error:
                        sufficiency = "invalid_after_retries"
                        attempt["evidence_sufficiency_error"] = str(error)
                    attempt["evidence_sufficiency"] = sufficiency
                    if sufficiency == "sufficient":
                        stop_reason = "evidence_sufficient"
                        break
                else:
                    attempt["evidence_sufficiency"] = "skipped_insufficient_evidence"

            def parse_continuation(response: str) -> dict[str, Any]:
                decision = parse_json_object(response)
                continue_search = _required_bool(
                    decision.get("continue_search"), "continue_search"
                )
                decision["continue_search"] = continue_search
                if continue_search:
                    next_search = decision.get("next_search")
                    if not isinstance(next_search, Mapping):
                        raise ModelOutputError(
                            "Continuation response is missing next_search"
                        )
                    candidate = SearchAction.from_mapping(
                        next_search,
                        int(self._retrieval_config.get("default_per_call_limit", 10)),
                    )
                    if not candidate.tool_name or not candidate.query:
                        raise ModelOutputError(
                            "Continuation response contains an incomplete search"
                        )
                    if "limit" not in next_search and "max_results" not in next_search:
                        raise ModelOutputError(
                            "Continuation next_search is missing its URL limit"
                        )
                    _required_positive_int(candidate.limit, "next_search.limit")
                return decision

            try:
                decision = self._caller.generate(
                    prompts.continuation_messages(
                        question,
                        self._tools.tools_info(),
                        history,
                        expose_budget=bool(self._condition.get("expose_running_budget")),
                        url_budget=plan.url_budget,
                        total_urls_used=total_urls_used,
                        round_num=round_num,
                        planned_rounds=planned_rounds,
                        used_tools=used_tools,
                    ),
                    self._settings["search_continuation"],
                    call_name=f"search_continuation_round_{round_num}",
                    parser=parse_continuation,
                )
            except ApplicationCallError as error:
                attempt["continuation_error"] = str(error)
                stop_reason = "continuation_invalid_after_retries"
                break
            assert isinstance(decision, dict)
            attempt["continuation_decision"] = decision
            if not _as_bool(decision.get("continue_search")):
                stop_reason = "continuation_decision_stopped"
                break
            next_search = decision.get("next_search")
            if not isinstance(next_search, Mapping):
                raise ModelOutputError("Continuation response is missing next_search")
            action = SearchAction.from_mapping(
                next_search,
                int(self._retrieval_config.get("default_per_call_limit", 10)),
            )
            if not action.tool_name or not action.query:
                raise ModelOutputError("Continuation response contains an incomplete search")

        return RetrievalResult(
            attempts=attempts,
            total_urls_used=total_urls_used,
            successful_rounds=successful_rounds,
            stop_reason=stop_reason,
        )


class SummarizationStage:
    def __init__(
        self,
        caller: ModelCaller,
        settings: GenerationSettings,
        prompt_profile: str = "medical",
    ):
        self._caller = caller
        self._settings = settings
        self._prompt_profile = prompt_profile

    def run(self, question: Question, retrieval: RetrievalResult) -> str:
        successful = [
            attempt
            for attempt in retrieval.attempts
            if attempt["tool_result"]["status"] == "success"
        ]
        collected = _history_text(successful) if successful else "No successful search results were obtained."
        response = self._caller.generate(
            prompts.summarization_messages(
                question, collected, profile=self._prompt_profile
            ),
            self._settings,
            call_name="summarization",
        )
        assert isinstance(response, str)
        return response


class SingleAgent:
    """One class owns Planning, Iterative Search and Summarization."""

    def __init__(self, planner: PlanningStage, retriever: RetrievalStage, synthesizer: SummarizationStage):
        self._planner = planner
        self._retriever = retriever
        self._synthesizer = synthesizer

    def run(self, question: Question) -> tuple[PlanningResult, RetrievalResult, str]:
        plan = self._planner.run(question)
        retrieval = self._retriever.run(question, plan)
        answer = self._synthesizer.run(question, retrieval)
        return plan, retrieval, answer


class PlanningRetrievalAgent:
    """Agent A in the two-agent workflow."""

    def __init__(self, planner: PlanningStage, retriever: RetrievalStage):
        self._planner = planner
        self._retriever = retriever

    def run(self, question: Question) -> tuple[PlanningResult, RetrievalResult]:
        plan = self._planner.run(question)
        return plan, self._retriever.run(question, plan)


class PlanningAgent:
    """Agent A in the three-agent workflow."""

    def __init__(self, planner: PlanningStage):
        self._planner = planner

    def run(self, question: Question) -> PlanningResult:
        return self._planner.run(question)


class RetrievalAgent:
    """Agent B in the three-agent workflow."""

    def __init__(self, retriever: RetrievalStage):
        self._retriever = retriever

    def run(self, question: Question, plan: PlanningResult) -> RetrievalResult:
        return self._retriever.run(question, plan)


class SynthesisAgent:
    """Final agent in the two- and three-agent workflows."""

    def __init__(self, synthesizer: SummarizationStage):
        self._synthesizer = synthesizer

    def run(self, question: Question, retrieval: RetrievalResult) -> str:
        return self._synthesizer.run(question, retrieval)


class ExperimentRunner:
    def __init__(
        self,
        *,
        backend: ModelBackend,
        model_key: str,
        agentic_workflow: str,
        url_budget_condition: str,
        experiment_config: Mapping[str, Any],
        tool_executor: ToolExecutor,
        prompt_profile: str = "medical",
        recovery_profile: str | None = None,
    ):
        if agentic_workflow not in {"single", "two", "three"}:
            raise ValueError(f"Unknown agentic workflow: {agentic_workflow}")
        conditions = experiment_config["conditions"]
        if url_budget_condition not in conditions:
            raise ValueError(f"Unknown URL-budget condition: {url_budget_condition}")

        self._backend = backend
        self._model_key = model_key
        self._agentic_workflow = agentic_workflow
        self._condition = url_budget_condition
        self._experiment_config = experiment_config
        self._tool_executor = tool_executor
        self._condition_config = conditions[url_budget_condition]
        self._allocation = experiment_config["agent_stage_allocation"][agentic_workflow]
        self._prompt_profile = prompt_profile
        self._recovery_profile = recovery_profile

    def run(self, question: Question) -> dict[str, Any]:
        from .config import generation_settings

        settings = generation_settings(
            self._experiment_config,
            language=question.language,
            agentic_workflow=self._agentic_workflow,
            recovery_profile=self._recovery_profile,
        )
        retry_config = self._experiment_config["application_retry"]
        caller = ModelCaller(
            self._backend,
            max_attempts=int(retry_config["max_attempts"]),
            retry_backoff_seconds=float(retry_config["retry_backoff_seconds"]),
        )
        retrieval_config = self._experiment_config["retrieval"]
        planner = PlanningStage(
            caller,
            settings["planning"],
            self._tool_executor.tools_info(),
            retrieval_config,
        )
        retriever = RetrievalStage(
            caller,
            settings,
            self._tool_executor,
            retrieval_config,
            self._condition_config,
            retry_config,
        )
        synthesizer = SummarizationStage(
            caller, settings["summarization"], self._prompt_profile
        )

        if self._agentic_workflow == "single":
            plan, retrieval, answer = SingleAgent(
                planner, retriever, synthesizer
            ).run(question)
        elif self._agentic_workflow == "two":
            plan, retrieval = PlanningRetrievalAgent(
                planner, retriever
            ).run(question)
            answer = SynthesisAgent(synthesizer).run(question, retrieval)
        else:
            plan = PlanningAgent(planner).run(question)
            retrieval = RetrievalAgent(retriever).run(question, plan)
            answer = SynthesisAgent(synthesizer).run(question, retrieval)

        output = dict(question.source_record)
        output.update(
            {
                "question_id": question.question_id,
                "experiment": {
                    "model_key": self._model_key,
                    "model_id": self._backend.model_id,
                    "language": question.language,
                    "agentic_workflow": self._agentic_workflow,
                    "url_budget_condition": self._condition,
                    "agent_stage_allocation": self._allocation,
                    "generation_settings": {
                        key: asdict(value) for key, value in settings.items()
                    },
                    "recovery_profile": self._recovery_profile,
                    "prompt_profile": self._prompt_profile,
                },
                "initial_analysis": dict(plan.raw),
                "search_attempts": list(retrieval.attempts),
                "reasoning_total_rounds": plan.planned_rounds,
                "implicate_rounds": len(retrieval.attempts),
                "reasoning_total_budget": plan.url_budget,
                "implicate_total_budget": retrieval.total_urls_used,
                "success_count": retrieval.successful_rounds,
                "retrieval_stop_reason": retrieval.stop_reason,
                "application_retry_events": list(caller.retry_events),
                "final_answer": answer,
                "status": "completed",
            }
        )
        return output
