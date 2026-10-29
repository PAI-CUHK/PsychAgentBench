"""Command-line routing for the six PERSIST and WideSearch OOD conditions."""

from __future__ import annotations

import argparse
import json
from dataclasses import dataclass
from itertools import product
from pathlib import Path
from typing import Sequence

import run_experiment

from .inputs import validate_ood_input


EXPERIMENTS_ROOT = Path(__file__).resolve().parents[1]
REPOSITORY_ROOT = EXPERIMENTS_ROOT.parent
DATASETS = REPOSITORY_ROOT / "datasets" / "processed"
ARTIFACTS = EXPERIMENTS_ROOT / "artifacts"

AGENT_STRUCTURES = ("single", "two", "three")
URL_BUDGET_CONDITIONS = ("with", "without")
CONDITION_MATRIX = tuple(product(AGENT_STRUCTURES, URL_BUDGET_CONDITIONS))


@dataclass(frozen=True)
class OODPreset:
    title: str
    artifact_directory: str
    input_path: Path
    languages: tuple[str, ...]
    prompt_profile: str


@dataclass(frozen=True)
class OODRun:
    experiment: str
    agentic_workflow: str
    url_budget: str
    language: str
    input_path: Path
    output_path: Path
    prompt_profile: str


PRESETS = {
    "persist": OODPreset(
        title="PERSIST out-of-domain experiment",
        artifact_directory="05_persist",
        input_path=DATASETS / "persist_1356.jsonl",
        languages=("en",),
        prompt_profile="medical",
    ),
    "widesearch": OODPreset(
        title="WideSearch out-of-domain experiment",
        artifact_directory="06_widesearch",
        input_path=DATASETS / "widesearch_200.jsonl",
        languages=("cn", "en"),
        prompt_profile="wide_search",
    ),
}


def _release_path(path: Path) -> str:
    resolved = path.resolve()
    try:
        return resolved.relative_to(REPOSITORY_ROOT).as_posix()
    except ValueError:
        return str(path)


def _canonical_output(
    preset: OODPreset,
    *,
    language: str,
    agentic_workflow: str,
    url_budget: str,
    output_root: Path = ARTIFACTS,
) -> Path:
    language_directory = "CN" if language == "cn" else "EN"
    filename = f"gpt_5_mini__{agentic_workflow}__{url_budget}.jsonl"
    return output_root / language_directory / preset.artifact_directory / filename


def _parser(preset: OODPreset) -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=preset.title)
    parser.add_argument("--agent-structure", choices=AGENT_STRUCTURES)
    parser.add_argument("--url-budget", choices=URL_BUDGET_CONDITIONS)
    parser.add_argument(
        "--all-conditions",
        action="store_true",
        help="Run all 3 agent structures x 2 URL-budget conditions",
    )
    if len(preset.languages) > 1:
        parser.add_argument(
            "--language",
            choices=("both",) + preset.languages,
            default="both",
            help="WideSearch defaults to both 100-item language partitions",
        )
    else:
        parser.set_defaults(language=preset.languages[0])
    parser.add_argument("--input", type=Path, default=preset.input_path)
    parser.add_argument(
        "--output-root",
        type=Path,
        default=ARTIFACTS,
        help="Root containing the canonical CN/ and EN/ artifact directories",
    )
    parser.add_argument("--limit", type=int, default=None)
    parser.add_argument("--no-resume", action="store_true")
    parser.add_argument(
        "--show-plan",
        action="store_true",
        help="Print all resolved cells without loading tools or calling a model",
    )
    return parser


def resolve_runs(name: str, argv: Sequence[str] | None = None) -> tuple[argparse.Namespace, list[OODRun]]:
    try:
        preset = PRESETS[name]
    except KeyError as error:
        raise ValueError(f"Unknown OOD preset: {name}") from error
    args = _parser(preset).parse_args(argv)

    selected = (args.agentic_workflow, args.url_budget)
    if args.all_conditions:
        if any(selected):
            raise SystemExit(
                "--all-conditions cannot be combined with --agent-structure or --url-budget"
            )
        conditions = CONDITION_MATRIX
    else:
        if not all(selected):
            raise SystemExit(
                "Select both --agent-structure and --url-budget, or use --all-conditions"
            )
        conditions = (selected,)

    if args.limit is not None and args.limit < 1:
        raise SystemExit("--limit must be a positive integer")
    languages = preset.languages if args.language == "both" else (args.language,)
    runs = [
        OODRun(
            experiment=name,
            agentic_workflow=agentic_workflow,
            url_budget=url_budget,
            language=language,
            input_path=args.input,
            output_path=_canonical_output(
                preset,
                language=language,
                agentic_workflow=agentic_workflow,
                url_budget=url_budget,
                output_root=args.output_root,
            ),
            prompt_profile=preset.prompt_profile,
        )
        for agentic_workflow, url_budget in conditions
        for language in languages
    ]
    return args, runs


def _plan_record(run: OODRun) -> dict[str, str]:
    return {
        "experiment": run.experiment,
        "model": "gpt_5_mini",
        "agentic_workflow": run.agentic_workflow,
        "url_budget": run.url_budget,
        "language": run.language,
        "input": _release_path(run.input_path),
        "output": _release_path(run.output_path),
        "prompt_profile": run.prompt_profile,
    }


def run_preset(name: str, argv: Sequence[str] | None = None) -> int:
    args, runs = resolve_runs(name, argv)
    plan = {
        "ood_experiment": name,
        "workflow_conditions": len(
            {(run.agentic_workflow, run.url_budget) for run in runs}
        ),
        "execution_cells": len(runs),
        "runs": [_plan_record(run) for run in runs],
    }
    if args.show_plan:
        print(json.dumps(plan, indent=2, ensure_ascii=False))
        return 0

    inventory = validate_ood_input(name, args.input)
    print(json.dumps({"validated_input": inventory}, ensure_ascii=False))
    for run in runs:
        forwarded = [
            "--model",
            "gpt_5_mini",
            "--agent-structure",
            run.agentic_workflow,
            "--url-budget",
            run.url_budget,
            "--input",
            str(run.input_path),
            "--output",
            str(run.output_path),
            "--input-format",
            "records",
            "--language",
            "chinese" if run.language == "cn" else "english",
            "--prompt-profile",
            run.prompt_profile,
        ]
        if args.limit is not None:
            forwarded.extend(("--limit", str(args.limit)))
        if args.no_resume:
            forwarded.append("--no-resume")
        status = run_experiment.main(forwarded)
        if status:
            return status
    return 0
