"""ToolUniverse retrieval calls and result normalization."""

from __future__ import annotations

import os
import signal
import threading
from contextlib import contextmanager
from types import FrameType
from typing import Any, Iterator, Mapping, Sequence

from .schemas import SearchAction, ToolResult


SEARCH_TOOLS = (
    "NICE_Clinical_Guidelines_Search",
    "EuropePMC_Guidelines_Search",
    "TRIP_Database_Guidelines_Search",
    "OpenAlex_Guidelines_Search",
    "WHO_Guidelines_Search",
    "PubMed_Guidelines_Search",
    "web_search",
)

FULL_TEXT_TOOLS = (
    "NICE_Guideline_Full_Text",
    "WHO_Guideline_Full_Text",
)

TOOL_DESCRIPTIONS = {
    "NICE_Clinical_Guidelines_Search": "UK NICE official guidelines",
    "EuropePMC_Guidelines_Search": "Europe PMC guidelines",
    "TRIP_Database_Guidelines_Search": "TRIP evidence-based database",
    "OpenAlex_Guidelines_Search": "OpenAlex scholarly database",
    "WHO_Guidelines_Search": "WHO international guidelines",
    "PubMed_Guidelines_Search": "PubMed peer-reviewed literature",
    "web_search": "general web search using DDGS",
    "NICE_Guideline_Full_Text": "complete NICE guideline content",
    "WHO_Guideline_Full_Text": "WHO page content and linked PDF files",
}


class RetrievalTimeoutError(TimeoutError):
    pass


@contextmanager
def _alarm_timeout(seconds: int) -> Iterator[None]:
    """Apply the archived SIGALRM timeout when execution is on the main thread."""

    if (
        seconds <= 0
        or threading.current_thread() is not threading.main_thread()
        or not hasattr(signal, "SIGALRM")
    ):
        yield
        return

    def handler(signum: int, frame: FrameType | None) -> None:
        del signum, frame
        raise RetrievalTimeoutError(f"Tool execution exceeded {seconds} seconds")

    previous = signal.getsignal(signal.SIGALRM)
    signal.signal(signal.SIGALRM, handler)
    signal.alarm(seconds)
    try:
        yield
    finally:
        signal.alarm(0)
        signal.signal(signal.SIGALRM, previous)


class ToolExecutor:
    def __init__(self, retrieval_config: Mapping[str, Any]):
        try:
            from tooluniverse import ToolUniverse
        except ImportError as error:
            raise RuntimeError("tooluniverse is required; install requirements.txt") from error

        self._tu = ToolUniverse()
        self._tu.load_tools()
        self._ncbi_api_key = os.environ.get("NCBI_API_KEY", "").strip()
        self._trip_timeout = int(retrieval_config.get("trip_timeout_seconds", 120))

    @staticmethod
    def tools_info() -> str:
        search_lines = [
            f"{name} (query, {'max_results' if name == 'web_search' else 'limit'}): {TOOL_DESCRIPTIONS[name]}"
            for name in SEARCH_TOOLS
        ]
        full_text_lines = [
            f"{name} (url): {TOOL_DESCRIPTIONS[name]}" for name in FULL_TEXT_TOOLS
        ]
        return "Search tools\n" + "\n".join(search_lines) + "\n\nFull-text extraction\n" + "\n".join(full_text_lines)

    def execute(self, action: SearchAction) -> ToolResult:
        if action.tool_name not in SEARCH_TOOLS + FULL_TEXT_TOOLS:
            return ToolResult(
                status="failed",
                tool_name=action.tool_name,
                query=action.query,
                requested_limit=action.limit,
                allocated_urls=0,
                error=f"Unknown retrieval tool: {action.tool_name}",
            )

        if action.tool_name in FULL_TEXT_TOOLS:
            parameters = {"url": action.query}
            allocated_urls = 0
        elif action.tool_name == "web_search":
            parameters = {"query": action.query, "max_results": action.limit}
            allocated_urls = action.limit
        else:
            parameters = {"query": action.query, "limit": action.limit}
            allocated_urls = action.limit
            if action.tool_name == "PubMed_Guidelines_Search" and self._ncbi_api_key:
                parameters["api_key"] = self._ncbi_api_key

        try:
            timeout = self._trip_timeout if action.tool_name == "TRIP_Database_Guidelines_Search" else 0
            with _alarm_timeout(timeout):
                raw = self._tu.run({"name": action.tool_name, "arguments": parameters})
            formatted = tuple(_normalize_results(raw))
            return ToolResult(
                status="success" if formatted else "empty",
                tool_name=action.tool_name,
                query=action.query,
                requested_limit=action.limit,
                allocated_urls=allocated_urls,
                results=formatted,
            )
        except Exception as error:
            return ToolResult(
                status="failed",
                tool_name=action.tool_name,
                query=action.query,
                requested_limit=action.limit,
                allocated_urls=allocated_urls,
                error=f"{type(error).__name__}: {error}",
            )


def _flatten(value: Any) -> Iterator[Any]:
    if isinstance(value, (list, tuple)):
        for item in value:
            yield from _flatten(item)
    else:
        yield value


def _normalize_results(raw: Any) -> Sequence[str]:
    if raw is None:
        return []
    formatted: list[str] = []
    for item in _flatten(raw):
        if isinstance(item, Mapping):
            title = item.get("title", "")
            source = item.get("source", item.get("type", item.get("journal", "")))
            date = item.get("date", item.get("publication_date", item.get("year", "")))
            content = (
                item.get("summary")
                or item.get("content")
                or item.get("abstract")
                or item.get("snippet")
                or item.get("description")
                or ""
            )
            link = item.get("url") or item.get("link") or item.get("pmid") or item.get("doi") or ""
            lines = []
            if title:
                lines.append(f"Title: {title}")
            if source:
                lines.append(f"Source: {source}")
            if date:
                lines.append(f"Date: {date}")
            if content:
                lines.append(f"Content: {content}")
            if link:
                label = "PMID" if item.get("pmid") else "DOI" if item.get("doi") else "Link"
                lines.append(f"{label}: {link}")
            if not lines:
                lines.append(f"Raw data: {dict(item)}")
            formatted.append("\n".join(lines))
        else:
            text = str(item)
            if text.strip():
                formatted.append(text)
    return formatted
