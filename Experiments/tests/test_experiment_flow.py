from copy import deepcopy
from pathlib import Path

from psychibench_experiments.config import load_yaml
from psychibench_experiments.experiment import ExperimentRunner, parse_json_object
from psychibench_experiments.schemas import Question, ToolResult


ROOT = Path(__file__).resolve().parents[1]


class FakeBackend:
    model_id = "fake-model"

    def __init__(self, responses):
        self.responses = iter(responses)
        self.calls = []

    def generate(self, messages, settings):
        self.calls.append((messages, settings))
        return next(self.responses)


class FakeTools:
    calls = []

    @staticmethod
    def tools_info():
        return "web_search (query, max_results): test search"

    def execute(self, action):
        self.calls.append(action)
        return ToolResult(
            status="success",
            tool_name=action.tool_name,
            query=action.query,
            requested_limit=action.limit,
            allocated_urls=action.limit,
            results=("Evidence " + "x" * 700,),
        )


def _plan():
    return (
        '{"reasoning_complexity":"simple","url_budget":20,'
        '"planned_rounds":2,"first_round":{"tool_name":"web_search",'
        '"query":"initial terms","limit":5,"reasoning":"test"}}'
    )


def _config():
    return load_yaml(ROOT / "configs" / "experiments.yaml")


def test_with_condition_adds_auxiliary_calls_and_continuation():
    backend = FakeBackend(
        [
            _plan(),
            "refined terms",
            "insufficient",
            '{"continue_search":true,"reasoning":"more",'
            '"next_search":{"tool_name":"web_search","query":"next",'
            '"limit":5,"reasoning":"test"}}',
            "second terms",
            "final answer",
        ]
    )
    tools = FakeTools()
    runner = ExperimentRunner(
        backend=backend,
        model_key="fake",
        agentic_workflow="three",
        url_budget_condition="with",
        experiment_config=_config(),
        tool_executor=tools,
    )
    result = runner.run(
        Question(
            question_id="1",
            prompt="Medical question",
            language="en",
            attachment="Standardized attachment text",
        )
    )

    system_prompts = [call[0][0]["content"] for call in backend.calls]
    assert any("generate optimal search keywords" in text for text in system_prompts)
    assert any("judge whether there is sufficient information" in text for text in system_prompts)
    assert any("decide whether to continue searching" in text for text in system_prompts)
    assert result["implicate_rounds"] == 2
    assert result["reasoning_total_budget"] == 100
    assert result["initial_analysis"]["model_reported_url_budget"] == 20
    assert result["experiment"]["generation_settings"]["planning"][
        "max_output_tokens"
    ] == 6000
    assert result["final_answer"] == "final answer"


def test_without_condition_uses_continuation_but_no_auxiliary_calls():
    backend = FakeBackend(
        [
            _plan(),
            '{"continue_search":true,"reasoning":"more",'
            '"next_search":{"tool_name":"web_search","query":"next",'
            '"limit":5,"reasoning":"test"}}',
            "final answer",
        ]
    )
    runner = ExperimentRunner(
        backend=backend,
        model_key="fake",
        agentic_workflow="single",
        url_budget_condition="without",
        experiment_config=_config(),
        tool_executor=FakeTools(),
    )
    result = runner.run(
        Question(question_id="1", prompt="Medical question", language="en")
    )

    system_prompts = [call[0][0]["content"] for call in backend.calls]
    assert any("decide whether to continue searching" in text for text in system_prompts)
    assert not any("generate optimal search keywords" in text for text in system_prompts)
    assert not any("judge whether there is sufficient information" in text for text in system_prompts)
    assert result["implicate_rounds"] == 2


def test_model_planned_rounds_are_not_capped_by_an_undisclosed_limit():
    continuation = (
        '{"continue_search":true,"reasoning":"more",'
        '"next_search":{"tool_name":"web_search","query":"next",'
        '"limit":1,"reasoning":"test"}}'
    )
    plan = (
        '{"reasoning_complexity":"simple","url_budget":100,'
        '"planned_rounds":21,"first_round":{"tool_name":"web_search",'
        '"query":"initial terms","limit":1,"reasoning":"test"}}'
    )
    backend = FakeBackend([plan] + [continuation] * 20 + ["final answer"])
    runner = ExperimentRunner(
        backend=backend,
        model_key="fake",
        agentic_workflow="single",
        url_budget_condition="without",
        experiment_config=_config(),
        tool_executor=FakeTools(),
    )

    result = runner.run(
        Question(question_id="long-plan", prompt="Medical question", language="en")
    )

    assert result["reasoning_total_rounds"] == 21
    assert result["implicate_rounds"] == 21
    assert result["retrieval_stop_reason"] == "planned_rounds_completed"


def test_json_parser_accepts_fenced_json():
    assert parse_json_object('```json\n{"continue_search": false}\n```') == {
        "continue_search": False
    }


def test_invalid_continuation_stops_retrieval_but_still_summarizes():
    backend = FakeBackend(
        [
            _plan(),
            "not json",
            "still not json",
            "invalid",
            "invalid again",
            "final answer from prior evidence",
        ]
    )
    config = deepcopy(_config())
    config["application_retry"]["retry_backoff_seconds"] = 0
    runner = ExperimentRunner(
        backend=backend,
        model_key="fake",
        agentic_workflow="two",
        url_budget_condition="without",
        experiment_config=config,
        tool_executor=FakeTools(),
    )

    result = runner.run(
        Question(question_id="1", prompt="Medical question", language="en")
    )

    assert result["retrieval_stop_reason"] == "continuation_invalid_after_retries"
    assert result["implicate_rounds"] == 1
    assert result["final_answer"] == "final answer from prior evidence"
    assert len(result["application_retry_events"]) == 4
