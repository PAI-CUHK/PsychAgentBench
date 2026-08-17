"""Dataset loading and append-only JSONL output."""

from __future__ import annotations

import json
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Iterator, Mapping, Sequence

from .attachment_cache import AttachmentTextCache, normalize_language
from .schemas import Question


MATCHED_PAIR_LANGUAGES = {
    "chinese": {"code": "zh", "directory": "cn"},
    "english": {"code": "en", "directory": "en"},
}

PAPER_INPUT_COUNTS = {
    "matched-pairs": {"zh": 47, "en": 47, "both": 94},
    "coverage-originals": {"zh": 11, "en": 13, "both": 24},
    "matched-variants": {"zh": 1645, "en": 1645, "both": 3290},
}


def load_records(path: str | Path) -> list[dict[str, Any]]:
    resolved = Path(path)
    if not resolved.exists():
        raise FileNotFoundError(f"Input dataset does not exist: {resolved}")
    text = resolved.read_text(encoding="utf-8").strip()
    if not text:
        return []
    if resolved.suffix.lower() == ".jsonl":
        values = [json.loads(line) for line in text.splitlines() if line.strip()]
    else:
        value = json.loads(text)
        values = value if isinstance(value, list) else [value]
    if not all(isinstance(item, dict) for item in values):
        raise ValueError("Every input record must be a JSON object")
    return values


def _first(record: Mapping[str, Any], names: Sequence[str], default: Any = "") -> Any:
    for name in names:
        if name in record and record[name] is not None:
            return record[name]
    return default


def iter_questions(records: Sequence[Mapping[str, Any]]) -> Iterator[Question]:
    seen: set[str] = set()
    for index, record in enumerate(records, 1):
        question_id = str(
            _first(
                record,
                (
                    "question_id",
                    "example_id",
                    "instance_id",
                    "No",
                    "query_id",
                    "id",
                    "pair_id",
                ),
                index,
            )
        )
        if question_id in seen:
            raise ValueError(f"Duplicate question identifier: {question_id}")
        seen.add(question_id)
        prompt = str(_first(record, ("prompt", "query", "question", "problem"))).strip()
        if not prompt:
            raise ValueError(f"Question {question_id} has no prompt/query/question field")
        yield Question(
            question_id=question_id,
            prompt=prompt,
            language=str(_first(record, ("language",), "unspecified")),
            attachment=str(_first(record, ("attachment", "attachment_content"))),
            reference_answer=str(_first(record, ("answer", "reference_answer", "ground_truth"))),
            source_record=dict(record),
        )


def is_matched_pair_dataset(records: Sequence[Mapping[str, Any]]) -> bool:
    return bool(records) and all(
        "pair_id" in record
        and isinstance(record.get("chinese"), Mapping)
        and isinstance(record.get("english"), Mapping)
        for record in records
    )


def validate_paper_input_contract(
    records: Sequence[Mapping[str, Any]], input_format: str
) -> None:
    """Enforce the released input inventories reported in the manuscript."""

    if input_format == "matched-pairs":
        if len(records) != 47:
            raise ValueError(
                f"The matched experiment requires 47 pair records; found {len(records)}"
            )
        pair_ids = []
        for row, record in enumerate(records, 1):
            if not isinstance(record.get("chinese"), Mapping) or not isinstance(
                record.get("english"), Mapping
            ):
                raise ValueError(f"Matched-pair row {row} requires Chinese and English payloads")
            try:
                pair_ids.append(int(record["pair_id"]))
            except (KeyError, TypeError, ValueError) as error:
                raise ValueError(f"Matched-pair row {row} has an invalid pair_id") from error
            for language_name in ("chinese", "english"):
                payload = record[language_name]
                if not str(payload.get("prompt", "")).strip():
                    raise ValueError(
                        f"Matched pair {pair_ids[-1]}/{language_name} has no prompt"
                    )
                if payload.get("attachment_index") is None:
                    raise ValueError(
                        f"Matched pair {pair_ids[-1]}/{language_name} has no attachment_index"
                    )
        if sorted(pair_ids) != list(range(1, 48)):
            raise ValueError("Matched pair_id values must be the sequential identifiers 1--47")
        return

    if input_format == "coverage-originals":
        if len(records) != 24:
            raise ValueError(
                f"The coverage-expansion experiment requires 24 queries; found {len(records)}"
            )
        languages: Counter[str] = Counter()
        query_ids = []
        for row, record in enumerate(records, 1):
            try:
                query_ids.append(int(record["query_id"]))
            except (KeyError, TypeError, ValueError) as error:
                raise ValueError(f"Coverage row {row} has an invalid query_id") from error
            language = normalize_language(str(record.get("language", "")))
            language_key = "chinese" if language == "zh" else "english"
            payload = record.get(language_key)
            if not isinstance(payload, Mapping):
                raise ValueError(
                    f"Coverage query {query_ids[-1]} is missing its {language_key} payload"
                )
            if not str(payload.get("prompt", "")).strip():
                raise ValueError(f"Coverage query {query_ids[-1]} has no prompt")
            if payload.get("attachment_index") is None:
                raise ValueError(
                    f"Coverage query {query_ids[-1]} has no attachment_index"
                )
            languages[language] += 1
        if sorted(query_ids) != list(range(1, 25)):
            raise ValueError("Coverage query_id values must be the sequential identifiers 1--24")
        if languages != Counter({"zh": 11, "en": 13}):
            raise ValueError(
                "Coverage expansion must contain 11 Chinese and 13 English queries"
            )
        return

    if input_format == "matched-variants":
        if len(records) != 3290:
            raise ValueError(
                f"The query-variant experiment requires 3,290 variants; found {len(records)}"
            )
        variants_by_parent: dict[tuple[int, str], list[tuple[int, str]]] = defaultdict(list)
        for row, record in enumerate(records, 1):
            try:
                pair_id = int(record["pair_id"])
                sequence = int(record["variant_sequence"])
            except (KeyError, TypeError, ValueError) as error:
                raise ValueError(f"Variant row {row} has an invalid identifier") from error
            original_prompt = str(record.get("original_prompt", "")).strip()
            variant_prompt = str(record.get("variant_prompt", "")).strip()
            group = str(record.get("variant_group", "")).strip()
            if not original_prompt or not variant_prompt:
                raise ValueError(f"Variant row {row} has an empty original or variant prompt")
            expected_group = "robustness" if sequence <= 32 else "stability"
            if sequence not in range(1, 36) or group != expected_group:
                raise ValueError(
                    f"Variant row {row} must use sequences 1--32 for robustness and "
                    "33--35 for stability"
                )
            variants_by_parent[(pair_id, original_prompt)].append((sequence, group))
        if len(variants_by_parent) != 94:
            raise ValueError(
                "Query variants must derive from 94 localized matched-set seed queries"
            )
        parent_pair_counts = Counter(pair_id for pair_id, _ in variants_by_parent)
        if parent_pair_counts != Counter({pair_id: 2 for pair_id in range(1, 48)}):
            raise ValueError(
                "Query variants must contain two localized seed queries for each matched pair"
            )
        expected = [(index, "robustness" if index <= 32 else "stability") for index in range(1, 36)]
        if any(sorted(values) != expected for values in variants_by_parent.values()):
            raise ValueError(
                "Each seed query must have 32 personality-conditioned and three paraphrase variants"
            )


def validate_selected_question_count(
    questions: Sequence[Question], input_format: str, language: str
) -> None:
    """Check the per-cell denominator after a released input is adapted."""

    expected = PAPER_INPUT_COUNTS.get(input_format)
    if expected is None:
        return
    normalized = "both" if language == "both" else normalize_language(language)
    expected_count = expected[normalized]
    if len(questions) != expected_count:
        raise ValueError(
            f"{input_format}/{normalized} must yield {expected_count} questions; "
            f"found {len(questions)}"
        )


def iter_matched_pair_questions(
    records: Sequence[Mapping[str, Any]],
    *,
    language: str,
    attachment_cache: AttachmentTextCache,
) -> Iterator[Question]:
    """Flatten matched pairs and attach the standardized language-level text."""

    languages = tuple(MATCHED_PAIR_LANGUAGES) if language == "both" else (language,)
    unknown = set(languages) - set(MATCHED_PAIR_LANGUAGES)
    if unknown:
        raise ValueError(f"Unknown matched-pair language: {sorted(unknown)}")

    for pair in records:
        pair_id = pair.get("pair_id")
        if pair_id is None:
            raise ValueError("Matched-pair record is missing pair_id")
        for language_name in languages:
            language_record = pair.get(language_name)
            if not isinstance(language_record, Mapping):
                raise ValueError(f"Pair {pair_id} is missing {language_name}")
            attachment_index = _first(language_record, ("attachment_index", "No"), None)
            if attachment_index is None:
                raise ValueError(
                    f"Pair {pair_id}/{language_name} is missing attachment_index"
                )
            prompt = str(language_record.get("prompt", "")).strip()
            if not prompt:
                raise ValueError(f"Pair {pair_id}/{language_name} is missing prompt")

            language_spec = MATCHED_PAIR_LANGUAGES[language_name]
            cached = attachment_cache.resolve(language_spec["code"], attachment_index)
            attachment_text = cached.attachment
            attachment_path = cached.attachment_path
            try:
                formatted_pair_id = f"{int(pair_id):02d}"
            except (TypeError, ValueError):
                formatted_pair_id = str(pair_id)
            question_id = f"pair_{formatted_pair_id}_{language_spec['code']}"
            source_record = dict(language_record)
            source_record.update(
                {
                    "question_id": question_id,
                    "pair_id": pair_id,
                    "language": language_spec["code"],
                    "attachment_index": attachment_index,
                    "attachment_path": attachment_path,
                    "attachment": attachment_text,
                }
            )
            yield Question(
                question_id=question_id,
                prompt=prompt,
                language=language_spec["code"],
                attachment=attachment_text,
                reference_answer=str(
                    _first(language_record, ("answer", "reference_answer", "ground_truth"))
                ),
                source_record=source_record,
            )


def iter_coverage_original_questions(
    records: Sequence[Mapping[str, Any]],
    *,
    language: str,
    attachment_cache: AttachmentTextCache,
) -> Iterator[Question]:
    """Read the 24 coverage-expansion originals and select one language."""

    requested = normalize_language(language)
    language_key = "chinese" if requested == "zh" else "english"
    for record in records:
        record_language = normalize_language(str(record.get("language", "")))
        if record_language != requested:
            continue
        query_id = record.get("query_id")
        language_record = record.get(language_key)
        if query_id is None or not isinstance(language_record, Mapping):
            raise ValueError("Coverage-original record is missing its query or language payload")
        attachment_index = _first(language_record, ("attachment_index", "No"), None)
        if attachment_index is None:
            raise ValueError(f"Coverage query {query_id} has no attachment_index")
        prompt = str(language_record.get("prompt", "")).strip()
        if not prompt:
            raise ValueError(f"Coverage query {query_id} has no prompt")
        cached = attachment_cache.resolve(requested, attachment_index)
        question_id = f"coverage_{int(query_id):02d}_{requested}"
        source_record = dict(language_record)
        source_record.update(
            {
                "question_id": question_id,
                "query_id": query_id,
                "language": requested,
                "selection_reason": record.get("selection_reason", ""),
                "attachment_index": int(attachment_index),
                "attachment_path": cached.attachment_path,
                "attachment": cached.attachment,
            }
        )
        yield Question(
            question_id=question_id,
            prompt=prompt,
            language=requested,
            attachment=cached.attachment,
            reference_answer=str(
                _first(language_record, ("answer", "reference_answer", "ground_truth"))
            ),
            source_record=source_record,
        )


def iter_matched_variant_questions(
    records: Sequence[Mapping[str, Any]],
    *,
    language: str,
    matched_pairs: Sequence[Mapping[str, Any]],
    attachment_cache: AttachmentTextCache,
) -> Iterator[Question]:
    """Read the 3,290 matched-query variants and recover their language metadata."""

    requested = normalize_language(language)
    language_key = "chinese" if requested == "zh" else "english"
    parent_lookup: dict[tuple[int, str], Mapping[str, Any]] = {}
    for pair in matched_pairs:
        pair_id = int(pair["pair_id"])
        payload = pair.get(language_key)
        if not isinstance(payload, Mapping):
            raise ValueError(f"Matched pair {pair_id} is missing {language_key}")
        parent_lookup[(pair_id, str(payload.get("prompt", "")).strip())] = payload

    seen: set[str] = set()
    for record in records:
        pair_id = int(record["pair_id"])
        original_prompt = str(record.get("original_prompt", "")).strip()
        parent = parent_lookup.get((pair_id, original_prompt))
        if parent is None:
            continue
        variant_sequence = int(record["variant_sequence"])
        variant_group = str(record.get("variant_group", "")).strip()
        attachment_index = int(
            _first(record, ("attachment_index",), parent.get("attachment_index"))
        )
        cached = attachment_cache.resolve(requested, attachment_index)
        question_id = (
            f"pair_{pair_id:02d}_{requested}_{variant_group}_{variant_sequence:02d}"
        )
        if question_id in seen:
            raise ValueError(f"Duplicate matched-variant identifier: {question_id}")
        seen.add(question_id)
        source_record = dict(record)
        source_record.update(
            {
                "question_id": question_id,
                "language": requested,
                "query_family": (
                    "personality_conditioned"
                    if variant_group == "robustness"
                    else "paraphrase"
                ),
                "attachment_index": attachment_index,
                "attachment_path": cached.attachment_path,
                "attachment": cached.attachment,
            }
        )
        prompt = str(record.get("variant_prompt", "")).strip()
        if not prompt:
            raise ValueError(f"Variant {question_id} has no variant_prompt")
        yield Question(
            question_id=question_id,
            prompt=prompt,
            language=requested,
            attachment=cached.attachment,
            source_record=source_record,
        )


def iter_input_questions(
    records: Sequence[Mapping[str, Any]],
    *,
    input_format: str = "auto",
    language: str = "both",
    attachment_cache: AttachmentTextCache | None = None,
    matched_pairs: Sequence[Mapping[str, Any]] | None = None,
) -> Iterator[Question]:
    matched = is_matched_pair_dataset(records)
    if input_format == "matched-pairs" or (input_format == "auto" and matched):
        if not matched:
            raise ValueError("Input was declared matched-pairs but does not have pair records")
        if attachment_cache is None:
            raise ValueError("attachment_cache is required for matched-pair input")
        yield from iter_matched_pair_questions(
            records,
            language=language,
            attachment_cache=attachment_cache,
        )
        return
    if input_format == "coverage-originals":
        if attachment_cache is None:
            raise ValueError("attachment_cache is required for coverage-originals")
        if language == "both":
            for item_language in ("chinese", "english"):
                yield from iter_coverage_original_questions(
                    records, language=item_language, attachment_cache=attachment_cache
                )
        else:
            yield from iter_coverage_original_questions(
                records, language=language, attachment_cache=attachment_cache
            )
        return
    if input_format == "matched-variants":
        if attachment_cache is None or matched_pairs is None:
            raise ValueError(
                "attachment_cache and matched_pairs are required for matched-variants"
            )
        if language == "both":
            for item_language in ("chinese", "english"):
                yield from iter_matched_variant_questions(
                    records,
                    language=item_language,
                    matched_pairs=matched_pairs,
                    attachment_cache=attachment_cache,
                )
        else:
            yield from iter_matched_variant_questions(
                records,
                language=language,
                matched_pairs=matched_pairs,
                attachment_cache=attachment_cache,
            )
        return
    if input_format not in {"auto", "records"}:
        raise ValueError(f"Unknown input format: {input_format}")
    requested = None if language == "both" else normalize_language(language)
    for question in iter_questions(records):
        if requested is None or normalize_language(question.language) == requested:
            yield question


def processed_question_ids(path: str | Path) -> set[str]:
    resolved = Path(path)
    if not resolved.exists():
        return set()
    processed = set()
    with resolved.open("r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, 1):
            if not line.strip():
                continue
            try:
                record = json.loads(line)
            except json.JSONDecodeError as error:
                raise ValueError(
                    f"Invalid JSONL in {resolved} at line {line_number}: {error}"
                ) from error
            identifier = _first(
                record,
                ("question_id", "example_id", "instance_id", "No", "query_id", "id"),
                None,
            )
            if identifier is not None:
                processed.add(str(identifier))
    return processed


def validate_output_identity(
    path: str | Path,
    *,
    model_key: str,
    agent_structure: str,
    url_budget_condition: str,
    language: str,
) -> None:
    resolved = Path(path)
    if not resolved.exists():
        return
    allowed_languages = (
        {"zh", "en"}
        if language == "both"
        else {normalize_language(language)}
    )
    with resolved.open("r", encoding="utf-8") as handle:
        for line_number, line in enumerate(handle, 1):
            if not line.strip():
                continue
            record = json.loads(line)
            experiment = record.get("experiment", {})
            expected = (model_key, agent_structure, url_budget_condition)
            observed = (
                experiment.get("model_key"),
                experiment.get("agent_structure"),
                experiment.get("url_budget_condition"),
            )
            if observed != expected:
                raise ValueError(
                    "Existing output belongs to a different experimental cell: "
                    f"expected {expected}, observed {observed} at line {line_number}"
                )
            observed_language = normalize_language(
                str(experiment.get("language", ""))
            )
            if observed_language not in allowed_languages:
                raise ValueError(
                    "Existing output belongs to a different language cell: "
                    f"expected {sorted(allowed_languages)}, observed "
                    f"{observed_language!r} at line {line_number}"
                )


def append_jsonl(path: str | Path, record: Mapping[str, Any]) -> None:
    resolved = Path(path)
    resolved.parent.mkdir(parents=True, exist_ok=True)
    with resolved.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(record, ensure_ascii=False) + "\n")
        handle.flush()
