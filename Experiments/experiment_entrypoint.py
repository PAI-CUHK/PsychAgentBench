"""Shared command-line routing for the four main experiment families."""

from __future__ import annotations

import argparse
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Sequence

import run_experiment


ROOT = Path(__file__).resolve().parent
DATASETS = ROOT.parent / "datasets" / "processed"
ARTIFACTS = ROOT / "artifacts"

API_MODELS = (
    "deepseek_v3_2",
    "gpt_5_mini",
    "gpt_5_1",
    "gemini_3_pro_preview",
)


def _release_path(path: Path) -> str:
    """Render repository files portably in plans and logs."""

    resolved = path.resolve()
    try:
        return resolved.relative_to(ROOT.parent).as_posix()
    except ValueError:
        return str(path)


@dataclass(frozen=True)
class ExperimentPreset:
    title: str
    artifact_directory: str
    input_path: Path
    input_format: str
    models: tuple[str, ...]
    languages: tuple[str, ...]
    prompt_profile: str = "medical"
    allow_qwen_recovery: bool = False


PRESETS = {
    "primary_matched": ExperimentPreset(
        title="Primary matched-language experiment",
        artifact_directory="01_primary_matched",
        input_path=DATASETS / "matched_pairs_47.jsonl",
        input_format="matched-pairs",
        models=API_MODELS,
        languages=("cn", "en"),
    ),
    "coverage_expansion": ExperimentPreset(
        title="Coverage-expansion experiment",
        artifact_directory="02_coverage_expansion",
        input_path=DATASETS / "coverage_originals_24.jsonl",
        input_format="coverage-originals",
        models=API_MODELS,
        languages=("cn", "en"),
    ),
    "qwen_exploratory": ExperimentPreset(
        title="Qwen exploratory experiment",
        artifact_directory="03_qwen_exploratory",
        input_path=DATASETS / "matched_pairs_47.jsonl",
        input_format="matched-pairs",
        models=("qwen3_4b_instruct_2507",),
        languages=("cn", "en"),
        allow_qwen_recovery=True,
    ),
    "query_variants": ExperimentPreset(
        title="Presentation-profile and paraphrase query-variant experiment",
        artifact_directory="04_query_variants",
        input_path=DATASETS / "matched_variants_3290.jsonl",
        input_format="matched-variants",
        models=("gpt_5_mini",),
        languages=("cn", "en"),
    ),
}


def _parser(preset: ExperimentPreset) -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=preset.title)
    if len(preset.models) > 1:
        parser.add_argument("--model", choices=preset.models, required=True)
    else:
        parser.set_defaults(model=preset.models[0])
    parser.add_argument(
        "--agent-structure",
        choices=("single", "two", "three"),
        required=True,
    )
    parser.add_argument(
        "--url-budget", choices=("with", "without"), required=True
    )
    if len(preset.languages) > 1:
        parser.add_argument("--language", choices=preset.languages, required=True)
    else:
        parser.set_defaults(language=preset.languages[0])
    parser.add_argument("--input", type=Path, default=preset.input_path)
    parser.add_argument(
        "--output",
        type=Path,
        default=None,
        help="Override the canonical artifacts path for this cell",
    )
    parser.add_argument("--limit", type=int, default=None)
    parser.add_argument("--no-resume", action="store_true")
    if preset.allow_qwen_recovery:
        parser.add_argument(
            "--recovery-profile",
            choices=("qwen_single_with",),
            default=None,
            help="Rerun only pending failed items with the reported recovery limits",
        )
    else:
        parser.set_defaults(recovery_profile=None)
    parser.add_argument(
        "--show-plan",
        action="store_true",
        help="Print the resolved cell without loading tools or calling a model",
    )
    return parser


def _canonical_output(
    preset: ExperimentPreset,
    *,
    language: str,
    model: str,
    agentic_workflow: str,
    url_budget: str,
) -> Path:
    language_directory = "CN" if language == "cn" else "EN"
    filename = f"{model}__{agentic_workflow}__{url_budget}.jsonl"
    return (
        ARTIFACTS
        / language_directory
        / preset.artifact_directory
        / filename
    )


def run_preset(name: str, argv: Sequence[str] | None = None) -> int:
    try:
        preset = PRESETS[name]
    except KeyError as error:
        raise ValueError(f"Unknown experiment preset: {name}") from error
    args = _parser(preset).parse_args(argv)
    output = args.output or _canonical_output(
        preset,
        language=args.language,
        model=args.model,
        agentic_workflow=args.agentic_workflow,
        url_budget=args.url_budget,
    )
    plan = {
        "experiment": name,
        "model": args.model,
        "agentic_workflow": args.agentic_workflow,
        "url_budget": args.url_budget,
        "language": args.language,
        "input": _release_path(args.input),
        "output": _release_path(output),
        "recovery_profile": args.recovery_profile,
    }
    recovery_limit = (
        run_experiment.RECOVERY_ITEM_LIMITS.get(args.recovery_profile)
        if args.recovery_profile
        else None
    )
    if recovery_limit is not None and args.limit not in (None, recovery_limit):
        raise SystemExit(
            f"{args.recovery_profile} recovery processes at most exactly "
            f"{recovery_limit} pending questions; omit --limit or use "
            f"--limit {recovery_limit}"
        )
    plan["limit"] = recovery_limit if recovery_limit is not None else args.limit
    if args.show_plan:
        print(json.dumps(plan, indent=2, ensure_ascii=False))
        return 0

    forwarded = [
        "--model",
        args.model,
        "--agent-structure",
        args.agentic_workflow,
        "--url-budget",
        args.url_budget,
        "--input",
        str(args.input),
        "--output",
        str(output),
        "--input-format",
        preset.input_format,
        "--language",
        "chinese" if args.language == "cn" else "english",
        "--prompt-profile",
        preset.prompt_profile,
    ]
    effective_limit = recovery_limit if recovery_limit is not None else args.limit
    if effective_limit is not None:
        forwarded.extend(("--limit", str(effective_limit)))
    if args.no_resume:
        forwarded.append("--no-resume")
    if args.recovery_profile:
        forwarded.extend(("--recovery-profile", args.recovery_profile))
    return run_experiment.main(forwarded)
