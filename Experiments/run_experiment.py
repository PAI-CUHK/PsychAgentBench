#!/usr/bin/env python3
"""Run one model × agentic-workflow × iterative-search-configuration cell."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Sequence

from psychibench_experiments.config import (
    experiment_matrix,
    load_model_spec,
    load_yaml,
    validate_configs,
)
from psychibench_experiments.attachment_cache import AttachmentTextCache
from psychibench_experiments.experiment import ExperimentRunner
from psychibench_experiments.io_utils import (
    append_jsonl,
    is_matched_pair_dataset,
    iter_input_questions,
    load_records,
    processed_question_ids,
    validate_paper_input_contract,
    validate_selected_question_count,
    validate_output_identity,
)
from psychibench_experiments.model_factory import build_model_backend
from psychibench_experiments.tool_calls import ToolExecutor


ROOT = Path(__file__).resolve().parent
DEFAULT_ATTACHMENT_TEXT = (
    ROOT.parent / "datasets" / "processed" / "attachment_text_120.jsonl"
)
DEFAULT_MATCHED_PAIRS = (
    ROOT.parent / "datasets" / "processed" / "matched_pairs_47.jsonl"
)

# Supplementary Methods report a targeted regeneration of twenty failed
# Qwen single-agent/with-budget items.  Keep the item count part of the
# recovery profile rather than relying on an incidental number of pending
# records in the output file.
RECOVERY_ITEM_LIMITS = {
    "qwen_single_with": 20,
}


def _load_environment() -> None:
    try:
        from dotenv import load_dotenv
    except ImportError as error:
        raise RuntimeError("python-dotenv is required; install requirements.txt") from error
    load_dotenv(ROOT / ".env", override=False)


def failure_output_path(output_path: Path) -> Path:
    """Keep failed generations auditable without contaminating analysis input."""

    return output_path.with_name(f"{output_path.stem}.failures{output_path.suffix}")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Run a PsychiBench model/workflow/URL-budget experimental cell."
    )
    parser.add_argument("--model", help="Model key from configs/models.yaml")
    parser.add_argument(
        "--agent-structure", choices=("single", "two", "three")
    )
    parser.add_argument("--url-budget", choices=("with", "without"))
    parser.add_argument("--input", type=Path, help="JSON or JSONL question dataset")
    parser.add_argument("--output", type=Path, help="Append-only JSONL output")
    parser.add_argument(
        "--input-format",
        choices=(
            "auto",
            "records",
            "matched-pairs",
            "coverage-originals",
            "matched-variants",
        ),
        default="auto",
        help="Auto-detect matched pairs or treat input as flat records",
    )
    parser.add_argument(
        "--language",
        choices=("chinese", "english", "both"),
        default="both",
        help="Language(s) selected when reading matched_pairs_47.jsonl",
    )
    parser.add_argument(
        "--attachment-text",
        type=Path,
        default=DEFAULT_ATTACHMENT_TEXT,
        help="Standardized 120-record attachment-text cache",
    )
    parser.add_argument(
        "--matched-pairs",
        type=Path,
        default=DEFAULT_MATCHED_PAIRS,
        help="Parent pair file used to recover language metadata for variants",
    )
    parser.add_argument(
        "--prompt-profile",
        choices=("medical", "wide_search"),
        default="medical",
    )
    parser.add_argument(
        "--recovery-profile",
        choices=("qwen_single_with",),
        default=None,
        help="Targeted Qwen recovery settings described in Supplementary Methods",
    )
    parser.add_argument(
        "--experiments-config",
        type=Path,
        default=ROOT / "configs" / "experiments.yaml",
    )
    parser.add_argument(
        "--models-config",
        type=Path,
        default=ROOT / "configs" / "models.yaml",
    )
    parser.add_argument("--limit", type=int, default=None, help="Process at most N pending questions")
    parser.add_argument("--no-resume", action="store_true", help="Refuse an existing output file")
    parser.add_argument("--list-matrix", action="store_true", help="Print the 30 configured cells and exit")
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    experiment_config = load_yaml(args.experiments_config)
    model_config = load_yaml(args.models_config)
    validate_configs(experiment_config, model_config)

    if args.list_matrix:
        print(json.dumps(experiment_matrix(experiment_config), indent=2))
        return 0

    missing = [
        flag
        for flag, value in (
            ("--model", args.model),
            ("--agent-structure", args.agentic_workflow),
            ("--url-budget", args.url_budget),
            ("--input", args.input),
            ("--output", args.output),
        )
        if value is None
    ]
    if missing:
        raise SystemExit(f"The following arguments are required: {', '.join(missing)}")
    if args.limit is not None and args.limit < 1:
        raise SystemExit("--limit must be a positive integer")
    if args.recovery_profile and not (
        args.model == "qwen3_4b_instruct_2507"
        and args.agentic_workflow == "single"
        and args.url_budget == "with"
    ):
        raise SystemExit(
            "qwen_single_with recovery is restricted to Qwen, single-agent, "
            "with-URL-budget reruns"
        )
    recovery_limit = (
        RECOVERY_ITEM_LIMITS.get(args.recovery_profile)
        if args.recovery_profile
        else None
    )
    if recovery_limit is not None and args.limit not in (None, recovery_limit):
        raise SystemExit(
            f"{args.recovery_profile} recovery processes at most exactly "
            f"{recovery_limit} pending questions; omit --limit or use "
            f"--limit {recovery_limit}"
        )

    allowed_models = set(experiment_config["matrix"]["models"])
    if args.model not in allowed_models:
        raise SystemExit(f"Unknown model {args.model!r}; choose from {sorted(allowed_models)}")

    output_path = args.output.resolve()
    if args.no_resume and output_path.exists():
        raise SystemExit(f"Output already exists and --no-resume was supplied: {output_path}")
    for existing_path in (output_path, failure_output_path(output_path)):
        validate_output_identity(
            existing_path,
            model_key=args.model,
            agentic_workflow=args.agentic_workflow,
            url_budget_condition=args.url_budget,
            language=args.language,
        )

    input_records = load_records(args.input)
    resolved_input_format = args.input_format
    if resolved_input_format == "auto" and is_matched_pair_dataset(input_records):
        resolved_input_format = "matched-pairs"
    if resolved_input_format in {
        "matched-pairs",
        "coverage-originals",
        "matched-variants",
    }:
        validate_paper_input_contract(input_records, resolved_input_format)
    uses_attachments = args.input_format in {
        "matched-pairs",
        "coverage-originals",
        "matched-variants",
    }
    # Auto-detected matched-pair inputs also use the standardized cache.
    if args.input_format == "auto":
        uses_attachments = is_matched_pair_dataset(input_records)
    attachment_cache = (
        AttachmentTextCache.from_jsonl(args.attachment_text) if uses_attachments else None
    )
    if attachment_cache is not None:
        attachment_cache.validate_release_inventory()
    parent_pairs = None
    if args.input_format == "matched-variants":
        parent_pairs = load_records(args.matched_pairs)
        validate_paper_input_contract(parent_pairs, "matched-pairs")
    questions = list(
        iter_input_questions(
            input_records,
            input_format=args.input_format,
            language=args.language,
            attachment_cache=attachment_cache,
            matched_pairs=parent_pairs,
        )
    )
    validate_selected_question_count(questions, resolved_input_format, args.language)

    _load_environment()
    model_spec = load_model_spec(model_config, args.model)
    backend = build_model_backend(model_spec, model_config)
    tool_executor = ToolExecutor(experiment_config["retrieval"])
    runner = ExperimentRunner(
        backend=backend,
        model_key=args.model,
        agentic_workflow=args.agentic_workflow,
        url_budget_condition=args.url_budget,
        experiment_config=experiment_config,
        tool_executor=tool_executor,
        prompt_profile=args.prompt_profile,
        recovery_profile=args.recovery_profile,
    )

    processed = processed_question_ids(output_path)
    pending = [question for question in questions if question.question_id not in processed]
    effective_limit = recovery_limit if recovery_limit is not None else args.limit
    if effective_limit is not None:
        pending = pending[: effective_limit]

    print(
        f"Starting {args.model} | {args.agentic_workflow} | {args.url_budget}; "
        f"{len(pending)} pending of {len(questions)} questions"
    )
    for index, question in enumerate(pending, 1):
        print(f"[{index}/{len(pending)}] question_id={question.question_id}")
        try:
            record = runner.run(question)
        except Exception as error:
            record = dict(question.source_record)
            record.update(
                {
                    "question_id": question.question_id,
                    "experiment": {
                        "model_key": args.model,
                        "model_id": model_spec.model_id,
                        "language": question.language,
                        "agentic_workflow": args.agentic_workflow,
                        "url_budget_condition": args.url_budget,
                        "recovery_profile": args.recovery_profile,
                    },
                    "status": "failed",
                    "error": f"{type(error).__name__}: {error}",
                }
            )
        if record.get("status") == "failed":
            failed_path = failure_output_path(output_path)
            append_jsonl(failed_path, record)
            print(f"Generation failed; audit record: {failed_path}")
        else:
            append_jsonl(output_path, record)

    print(f"Completed. Output: {output_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
