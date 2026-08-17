"""WideSearch table evaluation reproduced from the archived benchmark notebook."""

from __future__ import annotations

import json
import re
from datetime import datetime
from difflib import SequenceMatcher
from pathlib import Path
from statistics import fmean
from typing import Any, Callable, Mapping, Sequence

import pandas as pd


SemanticJudge = Callable[[str, str, str], float]


def extract_markdown_table(text: Any) -> list[str] | None:
    if not text or str(text).strip().upper() in {"N/A", "NA", "NONE", ""}:
        return None
    table_lines = []
    in_table = False
    for line in str(text).strip().splitlines():
        stripped = line.strip()
        if "|" in stripped and not stripped.startswith("```"):
            in_table = True
            table_lines.append(stripped)
        elif in_table:
            break
    return table_lines if len(table_lines) >= 3 else None


def parse_markdown_table(text: Any) -> pd.DataFrame | None:
    table_lines = extract_markdown_table(text)
    if table_lines is None:
        return None
    headers = [cell.strip() for cell in table_lines[0].strip("|").split("|")]
    headers = [header for header in headers if header]
    if not headers:
        return None
    data_start = 1
    for index in range(1, len(table_lines)):
        if re.match(r"^[\s|:\-]+$", table_lines[index]):
            data_start = index + 1
            break
    rows = []
    for line in table_lines[data_start:]:
        cells = [cell.strip() for cell in line.strip("|").split("|")]
        cells = cells[: len(headers)] + [""] * max(0, len(headers) - len(cells))
        rows.append(cells)
    if not rows:
        return None
    frame = pd.DataFrame(rows, columns=headers)
    frame = frame.replace("", pd.NA).dropna(how="all").fillna("")
    return frame.reset_index(drop=True)


def load_gold(gold_dir: str | Path, instance_id: str) -> pd.DataFrame:
    path = Path(gold_dir) / f"{instance_id}.csv"
    if not path.is_file():
        raise FileNotFoundError(f"WideSearch gold file not found: {path}")
    return pd.read_csv(path, dtype=str).fillna("")


def parse_evaluation(value: Any) -> dict[str, Any]:
    if isinstance(value, Mapping):
        return dict(value)
    if isinstance(value, str) and value.strip():
        parsed = json.loads(value)
        return dict(parsed) if isinstance(parsed, Mapping) else {}
    return {}


def normalize_string(value: Any) -> str:
    if value is None:
        return ""
    text = re.sub(r"\s+", " ", str(value).strip().lower())
    return re.sub(r"[^\w\s]", "", text).strip()


def match_columns(
    predicted: Sequence[str], gold: Sequence[str], threshold: float = 0.55
) -> dict[str, str]:
    mapping = {}
    used_gold = set()
    pred_normalized = {normalize_string(column): column for column in predicted}
    gold_normalized = {normalize_string(column): column for column in gold}
    for normalized, column in pred_normalized.items():
        if normalized in gold_normalized and gold_normalized[normalized] not in used_gold:
            mapping[column] = gold_normalized[normalized]
            used_gold.add(gold_normalized[normalized])
    remaining_pred = [column for column in predicted if column not in mapping]
    remaining_gold = [column for column in gold if column not in used_gold]
    for pred_column in remaining_pred:
        best_score, best_gold = 0.0, None
        for gold_column in remaining_gold:
            score = SequenceMatcher(
                None, normalize_string(pred_column), normalize_string(gold_column)
            ).ratio()
            if score > best_score:
                best_score, best_gold = score, gold_column
        if best_score >= threshold and best_gold is not None:
            mapping[pred_column] = best_gold
            remaining_gold.remove(best_gold)
    return mapping


def exact_match_score(predicted: Any, gold: Any) -> float:
    return float(normalize_string(predicted) == normalize_string(gold))


def numerical_match_score(
    predicted: Any, gold: Any, rel_tol: float = 0.05, abs_tol: float = 0.5
) -> float:
    try:
        pred_value = float(re.sub(r"[^\d.\-+eE]", "", str(predicted)))
        gold_value = float(re.sub(r"[^\d.\-+eE]", "", str(gold)))
    except (TypeError, ValueError):
        return exact_match_score(predicted, gold)
    if gold_value == 0:
        return float(abs(pred_value) <= abs_tol)
    return float(
        abs(pred_value - gold_value) / abs(gold_value) <= rel_tol
        or abs(pred_value - gold_value) <= abs_tol
    )


def _parse_date(value: Any):
    cleaned = re.sub(r"(\d+)(st|nd|rd|th)", r"\1", str(value).strip())
    formats = (
        "%Y-%m-%d", "%Y/%m/%d", "%m/%d/%Y", "%d/%m/%Y",
        "%B %d, %Y", "%b %d, %Y", "%d %B %Y", "%d %b %Y",
        "%B %d %Y", "%b %d %Y", "%Y.%m.%d", "%Y年%m月%d日",
        "%m-%d-%Y", "%d-%m-%Y",
    )
    for date_format in formats:
        try:
            return datetime.strptime(cleaned, date_format).date()
        except ValueError:
            continue
    try:
        return pd.to_datetime(value).date()
    except Exception:
        return None


def date_match_score(predicted: Any, gold: Any) -> float:
    pred_date, gold_date = _parse_date(predicted), _parse_date(gold)
    if pred_date and gold_date:
        return float(pred_date == gold_date)
    return exact_match_score(predicted, gold)


def url_match_score(predicted: Any, gold: Any) -> float:
    def normalize_url(value: Any) -> str:
        text = str(value).strip().lower().rstrip("/")
        text = re.sub(r"^https?://", "", text)
        text = re.sub(r"^www\.", "", text)
        return re.sub(r"[?#].*$", "", text).rstrip("/")

    pred_url, gold_url = normalize_url(predicted), normalize_url(gold)
    if pred_url == gold_url:
        return 1.0
    if pred_url in gold_url or gold_url in pred_url:
        return 0.8
    return 0.0


def fuzzy_match_score(predicted: Any, gold: Any, threshold: float = 0.8) -> float:
    pred_value, gold_value = normalize_string(predicted), normalize_string(gold)
    if pred_value == gold_value:
        return 1.0
    if pred_value and gold_value and (pred_value in gold_value or gold_value in pred_value):
        return 0.9
    ratio = SequenceMatcher(None, pred_value, gold_value).ratio()
    return 1.0 if ratio >= threshold else ratio if ratio >= 0.5 else 0.0


def score_cell(
    predicted: Any,
    gold: Any,
    evaluation_type: str,
    criterion: str,
    semantic_judge: SemanticJudge | None,
    allow_fuzzy_fallback: bool,
) -> float:
    pred_value, gold_value = str(predicted).strip(), str(gold).strip()
    if not pred_value and not gold_value:
        return 1.0
    if not pred_value or not gold_value:
        return 0.0
    metric = str(evaluation_type).lower().strip()
    if "exact" in metric:
        return exact_match_score(pred_value, gold_value)
    if any(name in metric for name in ("numer", "float", "int", "number")):
        return numerical_match_score(pred_value, gold_value)
    if "date" in metric:
        return date_match_score(pred_value, gold_value)
    if "url" in metric or "link" in metric:
        return url_match_score(pred_value, gold_value)
    if any(name in metric for name in ("llm", "judge", "semantic")):
        if semantic_judge is not None:
            return semantic_judge(pred_value, gold_value, criterion)
        if not allow_fuzzy_fallback:
            raise RuntimeError(
                "WideSearch requires its GPT-4.1 semantic judge; use "
                "--allow-fuzzy-fallback only for diagnostics"
            )
        return fuzzy_match_score(pred_value, gold_value)
    return max(exact_match_score(pred_value, gold_value), fuzzy_match_score(pred_value, gold_value))


def get_eval_rules(evaluation: Mapping[str, Any]) -> dict[str, dict[str, str]]:
    pipeline = evaluation.get("eval_pipeline")
    if isinstance(pipeline, Mapping):
        rules = {}
        for column, specification in pipeline.items():
            if isinstance(specification, Mapping):
                metrics = specification.get("metric", ["fuzzy"])
                if isinstance(metrics, str):
                    metrics = [metrics]
                rules[str(column)] = {
                    "type": str(metrics[0]) if metrics else "fuzzy",
                    "criterion": str(specification.get("criterion", "")),
                }
        return rules
    return {}


def find_primary_keys(evaluation: Mapping[str, Any], gold: pd.DataFrame) -> list[str]:
    value = evaluation.get("unique_columns") or evaluation.get("primary_key")
    if value:
        return [str(value)] if isinstance(value, str) else [str(item) for item in value]
    return [str(gold.columns[0])]


def align_rows(
    predicted: pd.DataFrame,
    gold: pd.DataFrame,
    primary_keys: Sequence[str],
    column_mapping: Mapping[str, str],
) -> list[tuple[int, int]]:
    renamed = predicted.rename(columns=column_mapping)
    matched = []
    used_gold, used_predicted = set(), set()
    for primary_key in primary_keys:
        if primary_key not in renamed.columns or primary_key not in gold.columns:
            continue
        for pred_index in range(len(renamed)):
            if pred_index in used_predicted:
                continue
            pred_value = normalize_string(renamed.iloc[pred_index].get(primary_key, ""))
            if not pred_value:
                continue
            best_gold, best_score = -1, 0.0
            for gold_index in range(len(gold)):
                if gold_index in used_gold:
                    continue
                gold_value = normalize_string(gold.iloc[gold_index].get(primary_key, ""))
                score = 1.0 if pred_value == gold_value else SequenceMatcher(
                    None, pred_value, gold_value
                ).ratio()
                if score > best_score and score >= 0.65:
                    best_gold, best_score = gold_index, score
            if best_gold >= 0:
                matched.append((pred_index, best_gold))
                used_predicted.add(pred_index)
                used_gold.add(best_gold)
    return matched


def evaluate_instance(
    predicted_answer: str,
    gold: pd.DataFrame,
    evaluation: Mapping[str, Any],
    semantic_judge: SemanticJudge | None = None,
    *,
    allow_fuzzy_fallback: bool = False,
) -> dict[str, Any]:
    result = {
        "success": 0,
        "row_precision": 0.0, "row_recall": 0.0, "row_f1": 0.0,
        "item_precision": 0.0, "item_recall": 0.0, "item_f1": 0.0,
        "n_pred_rows": 0, "n_gold_rows": len(gold), "n_matched_rows": 0,
        "n_correct_items": 0, "n_gold_items": 0, "n_pred_items": 0,
        "details": "",
    }
    predicted = parse_markdown_table(predicted_answer)
    if predicted is None or len(predicted) == 0:
        result["details"] = "FAIL: cannot parse markdown table"
        result["n_gold_items"] = len(gold) * len(gold.columns)
        return result
    result["n_pred_rows"] = len(predicted)
    column_mapping = match_columns(list(predicted.columns), list(gold.columns))
    if not column_mapping:
        result["details"] = "FAIL: no column names matched"
        result["n_gold_items"] = len(gold) * len(gold.columns)
        return result
    scoring_columns = [
        column for column in gold.columns if column in set(column_mapping.values())
    ]
    rules = get_eval_rules(evaluation)
    matched = align_rows(
        predicted, gold, find_primary_keys(evaluation, gold), column_mapping
    )
    result["n_matched_rows"] = len(matched)
    renamed = predicted.rename(columns=column_mapping)
    correct_items = 0
    fully_correct_rows = 0
    for pred_index, gold_index in matched:
        row_correct = True
        for column in scoring_columns:
            rule = rules.get(column, {"type": "fuzzy", "criterion": ""})
            score = score_cell(
                renamed.iloc[pred_index].get(column, ""),
                gold.iloc[gold_index].get(column, ""),
                rule.get("type", "fuzzy"),
                rule.get("criterion", ""),
                semantic_judge,
                allow_fuzzy_fallback,
            )
            if score >= 0.8:
                correct_items += 1
            else:
                row_correct = False
        if row_correct:
            fully_correct_rows += 1

    pred_rows, gold_rows = len(predicted), len(gold)
    scoring_count, gold_column_count = len(scoring_columns), len(gold.columns)
    pred_items, gold_items = pred_rows * scoring_count, gold_rows * scoring_count
    row_precision = len(matched) / max(pred_rows, 1)
    row_recall = len(matched) / max(gold_rows, 1)
    row_f1 = 2 * row_precision * row_recall / max(row_precision + row_recall, 1e-10)
    item_precision = correct_items / max(pred_items, 1)
    item_recall = correct_items / max(gold_items, 1)
    item_f1 = 2 * item_precision * item_recall / max(item_precision + item_recall, 1e-10)
    success = int(
        fully_correct_rows == gold_rows
        and pred_rows == gold_rows
        and scoring_count == gold_column_count
    )
    result.update(
        {
            "success": success,
            "row_precision": round(row_precision, 4),
            "row_recall": round(row_recall, 4),
            "row_f1": round(row_f1, 4),
            "item_precision": round(item_precision, 4),
            "item_recall": round(item_recall, 4),
            "item_f1": round(item_f1, 4),
            "n_correct_items": correct_items,
            "n_gold_items": gold_items,
            "n_pred_items": pred_items,
            "n_matched_cols": scoring_count,
            "n_gold_cols": gold_column_count,
            "row_fully_correct": fully_correct_rows,
            "details": (
                f"Rows: {len(matched)}/{gold_rows} matched, {fully_correct_rows} fully correct | "
                f"Cols: {scoring_count}/{gold_column_count} | "
                f"Items: {correct_items}/{gold_items} correct"
            ),
        }
    )
    return result


def summarize_instances(instances: Mapping[str, Mapping[str, Any]]) -> dict[str, Any]:
    values = list(instances.values())
    n = len(values)
    if not n:
        raise ValueError("Cannot summarize an empty WideSearch result")
    average = lambda key: round(fmean(float(value[key]) for value in values), 4)
    success_count = sum(int(value["success"]) for value in values)
    return {
        "n_instances": n,
        "success_rate": average("success"),
        "sr_count": f"{success_count}/{n}",
        "row_precision": average("row_precision"),
        "row_recall": average("row_recall"),
        "row_f1": average("row_f1"),
        "item_precision": average("item_precision"),
        "item_recall": average("item_recall"),
        "item_f1": average("item_f1"),
        "instances": dict(instances),
    }

