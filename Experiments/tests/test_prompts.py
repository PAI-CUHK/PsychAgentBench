from psychibench_experiments.prompts import continuation_messages, summarization_messages
from psychibench_experiments.schemas import Question


def _system_prompt(expose_budget: bool) -> str:
    messages = continuation_messages(
        Question(question_id="1", prompt="Question"),
        "tools",
        "history",
        expose_budget=expose_budget,
        url_budget=100,
        total_urls_used=20,
        round_num=1,
        planned_rounds=3,
        used_tools=["web_search"],
    )
    return messages[0]["content"]


def test_both_conditions_use_the_same_continuation_decision():
    assert "decide whether to continue searching" in _system_prompt(True)
    assert "decide whether to continue searching" in _system_prompt(False)


def test_running_budget_appears_only_in_with_condition():
    assert "Remaining budget: 80" in _system_prompt(True)
    assert "Remaining budget" not in _system_prompt(False)


def test_widesearch_uses_table_synthesis_instead_of_medical_advice():
    messages = summarization_messages(
        Question(question_id="ws_en_001", prompt="Return a Markdown table", language="en"),
        "retrieved evidence",
        profile="wide_search",
    )
    assert "data collection and organization" in messages[0]["content"]
    assert "Markdown" in messages[0]["content"]
    assert "medical advice" not in messages[0]["content"]


def test_medical_summarization_receives_standardized_attachment_text():
    messages = summarization_messages(
        Question(
            question_id="1",
            prompt="Question",
            language="en",
            attachment="standardized attachment text",
        ),
        "retrieved evidence",
    )
    user_message = messages[1]["content"]
    assert (
        "Original Task: Question\n\n"
        "Attachment Information: standardized attachment text\n\n"
        "Collected Information from Search:"
    ) in user_message


def test_medical_summarization_omits_attachment_label_when_none_exists():
    messages = summarization_messages(
        Question(question_id="1", prompt="Question", language="en"),
        "retrieved evidence",
    )
    assert "Original Task: Question" in messages[1]["content"]
    assert "Attachment Information" not in messages[1]["content"]
