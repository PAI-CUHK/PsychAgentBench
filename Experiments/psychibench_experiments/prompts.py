"""Canonical English prompt templates reported in the Methods appendix."""

from __future__ import annotations

from typing import Sequence

from .schemas import Question, SearchAction


def standardized_query_text(question: Question) -> str:
    """Return the paper-defined query: prompt plus standardized attachment text."""

    if not question.attachment:
        return question.prompt
    return f"{question.prompt}\n\nAttachment Information: {question.attachment}"


def planning_messages(question: Question, tools_info: str) -> list[dict[str, str]]:
    system = f"""You are a professional information retrieval expert. Please analyze
medical questions, evaluate complexity, formulate overall search plan,
and design first round search strategy.

Available tools:
{tools_info}

Please return analysis results in JSON format:
{{
    "content_understanding": "Detailed understanding and analysis of questions and attachments",
    "reasoning_complexity": "simple/medium/complex",
    "complexity_reasoning": "Specific reasons for complexity judgment",
    "url_budget": "Set total budget based on complexity (simple:100, medium:150, complex:200)",
    "planned_rounds": "Planned total search rounds, you can set planned search rounds according to task conditions",
    "first_round": {{
        "tool_name": "Selected search tool name",
        "query": "Carefully designed search keywords (1-3 keywords)",
        "limit": "URL count allocated for first round",
        "reasoning": "Detailed reasons for selecting the tool, keywords and URL count"
    }}
}}"""
    attachment = f"Attachment Information: {question.attachment}" if question.attachment else "No attachment"
    user = f"""Medical Question: {question.prompt}
{attachment}

Please analyze this question and formulate initial search strategy.
Note parameter differences:
- Most search tools use 'limit' parameter (indicates number of callable URLs)
- web_search tool uses 'max_results' parameter (indicates maximum number of results returned)"""
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]


def keyword_messages(
    question: Question,
    action: SearchAction,
    history: str,
) -> list[dict[str, str]]:
    system = f"""You are a medical information retrieval expert. Based on the question,
attachment and search history, generate optimal search keywords for the current round.

Current round plan:
- Tool: {action.tool_name}
- Allocated URL count: {action.limit}

Keyword generation principles:
1. Focus closely on the core needs of the question
2. Consider results and deficiencies from previous searches
3. Carefully design 1-3 search keywords, adjusting to Chinese or English keywords based on the specific tool
4. Avoid repeating previously failed keywords

Please return only the search keywords, without any other content."""
    attachment = question.attachment if question.attachment else "No attachment"
    user = f"""Original question: {question.prompt}
Attachment information: {attachment}

Search history:
{history or 'No previous searches'}

Please generate optimal search keywords for the current round (1-3 words):"""
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]


def sufficiency_messages(question: Question, evidence_excerpt: str) -> list[dict[str, str]]:
    system = """You are a medical information evaluation expert. Based on the obtained
search results, judge whether there is sufficient information to answer the user's question.

Evaluation criteria:
1. Whether the information volume is sufficient
2. Whether the information quality is reliable
3. Whether it covers the main aspects of the question
4. Whether there are authoritative medical sources

Please return "sufficient" or "insufficient", and return only one word."""
    attachment = question.attachment if question.attachment else "No attachment"
    user = f"""Original question: {question.prompt}
Attachment information: {attachment}

Obtained search results:
{evidence_excerpt}

Evaluate whether there is sufficient information to answer the question:"""
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]


def continuation_messages(
    question: Question,
    tools_info: str,
    history: str,
    *,
    expose_budget: bool,
    url_budget: int,
    total_urls_used: int,
    round_num: int,
    planned_rounds: int,
    used_tools: Sequence[str],
) -> list[dict[str, str]]:
    budget_block = ""
    if expose_budget:
        budget_block = f"""Current status:
- Total URL budget: {url_budget}
- Used: {total_urls_used}
- Remaining budget: {max(0, url_budget - total_urls_used)}
- Current round: {round_num}
- Planned total rounds: {planned_rounds}
- Tools already used: {', '.join(used_tools) if used_tools else 'None'}
Please allocate remaining budget reasonably.
"""
    system = f"""You are a medical information retrieval expert. Based on current search
results, decide whether to continue searching.

Available tools:
{tools_info}

{budget_block}
**Important search strategies**:
1. If using keywords did not find relevant information in the tool, should reduce and modify keywords, use the most critical 1 keyword for searching
2. If tool consistently fails to find information, switch to other tools

Please return decision in JSON format:
{{
    "continue_search": true/false,
    "reasoning": "Detailed reasons for continuing search or stopping, especially explain tool selection strategy",
    "next_search": {{
        "tool_name": "If continuing search, selected tool name",
        "query": "If continuing search, carefully designed search keywords 1-3 keywords",
        "limit": "If continuing search, allocated URL count (integer)",
        "reasoning": "If continuing search, reasons for selecting this tool and strategy"
    }}
}}

If there is sufficient information to answer the question, please set continue_search: false"""
    attachment = question.attachment if question.attachment else "No attachment"
    considerations = [
        "Whether current results are sufficient to answer the question, whether more information or different perspectives are needed",
    ]
    if expose_budget:
        considerations.append("Whether remaining budget is sufficient")
    considerations.append(
        "**Strategy diversity**: If a previous tool failed or results were poor, please pay special attention to modifying keywords, or using other tools"
    )
    numbered = "\n".join(f"{index}. {text}" for index, text in enumerate(considerations, 1))
    user = f"""Original question: {question.prompt}
Attachment information: {attachment}

Search history and results:
{history}

Based on the above information, please decide whether to continue searching. Consider especially:
{numbered}"""
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]


def summarization_messages(
    question: Question,
    collected_results: str,
    *,
    profile: str = "medical",
) -> list[dict[str, str]]:
    if profile == "wide_search":
        return wide_search_summarization_messages(question, collected_results)
    if profile != "medical":
        raise ValueError(f"Unknown prompt profile: {profile}")
    system = """You are a senior medical information integration expert. Your task is
to provide accurate, comprehensive, and professional medical advice based on retrieved medical information.

Your core responsibilities:
1. **Information integration**: In-depth analysis of all retrieval results, extract key medical information
2. **Professional judgment**: Based on evidence-based medicine principles, synthesize information from different sources
3. **Accurate answers**: Strictly answer based on search results, avoid unfounded speculation, if there are obvious inconsistencies between attachments and questions or user question information is uncertain, need to actively ask users for information clarification
4. **Safety advice**: Emphasize the importance of professional medical diagnosis, do not replace doctor's diagnosis

Standard requirements:
- **Accuracy priority**: Strictly based on search results, mark information sources
- **Professionalism**: Maintain scientific and authoritative nature of medical information
- **Comprehensibility**: Explain professional concepts in plain language
- **Completeness**: Comprehensively answer all aspects of user questions
- **Safety**: Appropriate medical disclaimers and medical advice
- **Honesty**: If information is insufficient, clearly state limitations
- **Source citation**: Clearly cite specific clinical guidelines, research sources, do not fabricate"""
    query = standardized_query_text(question)
    user = f"""Original Task: {query}

Collected Information from Search:
{collected_results}

Please act as a medical information integration expert and provide comprehensive, accurate medical advice based on the above information.

Note:
1. Please answer strictly based on collected information
2. Clearly mark information sources, such as specific papers or webpage information
3. If information is insufficient or uncertain, please honestly state limitations
4. Provide appropriate medical safety advice and medical guidance"""
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]


def wide_search_summarization_messages(
    question: Question, collected_results: str
) -> list[dict[str, str]]:
    """Language-specific table-synthesis prompts used for WideSearch."""

    if question.language == "zh":
        system = """你是资深的信息整合专家。你的任务是基于检索到的信息，为用户提供准确、全面、专业的回复。

要求标准：
- 严格基于搜索结果，标明信息来源，不要编造信息
- 全面回答原始任务要求的各个方面
- 输出必须严格遵循原始任务指定的格式，包括列名、数据格式和 Markdown 代码块包装
- 如果信息不足，应明确说明局限性"""
        user = f"""原始任务: {question.prompt}

收集到的搜索信息:
{collected_results}

请生成最终输出。严格遵循原始任务指定的格式，包含所有要求的列，并使用中文回答。"""
    else:
        system = """You are a professional data collection and organization expert. Your task is to organize all collected information into a well-structured Markdown table that exactly matches the format specified in the original task.

Requirements:
- Use only information supported by the collected search results; do not fabricate data
- Include every column and formatting element required by the original task
- Preserve the requested Markdown code-block wrapper when specified
- Use N/A when the requested information cannot be established from the retrieved evidence"""
        user = f"""Original Task: {question.prompt}

Collected Information from Search:
{collected_results}

Generate the final English output in exactly the format requested by the original task."""
    return [{"role": "system", "content": system}, {"role": "user", "content": user}]
