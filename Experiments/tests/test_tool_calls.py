import sys
from types import SimpleNamespace

from psychibench_experiments.schemas import SearchAction
from psychibench_experiments.tool_calls import ToolExecutor, _normalize_results


class FakeToolUniverse:
    def __init__(self):
        self.calls = []

    def load_tools(self):
        return None

    def run(self, call):
        self.calls.append(call)
        return [{"content": "complete result", "url": "https://example.org"}]


def test_search_tools_receive_only_the_parameters_reported_in_methods(monkeypatch):
    monkeypatch.setitem(
        sys.modules,
        "tooluniverse",
        SimpleNamespace(ToolUniverse=FakeToolUniverse),
    )
    executor = ToolExecutor({"trip_timeout_seconds": 120})

    for tool_name in (
        "TRIP_Database_Guidelines_Search",
        "OpenAlex_Guidelines_Search",
    ):
        result = executor.execute(
            SearchAction(tool_name=tool_name, query="search terms", limit=7)
        )
        assert result.status == "success"

    calls = executor._tu.calls
    assert calls[0]["arguments"] == {"query": "search terms", "limit": 7}
    assert calls[1]["arguments"] == {"query": "search terms", "limit": 7}


def test_result_normalization_does_not_apply_undisclosed_truncation():
    long_content = "x" * 5000
    normalized_mapping = _normalize_results(
        [{"title": "Complete", "content": long_content}]
    )
    normalized_text = _normalize_results([long_content])

    assert long_content in normalized_mapping[0]
    assert normalized_text == [long_content]
    assert "truncated" not in normalized_mapping[0].lower()
