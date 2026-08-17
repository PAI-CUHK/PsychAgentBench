#!/usr/bin/env python3
"""Rebuild analysis-ready rubric JSON arrays without making judge calls."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Sequence

from evalbench.aggregate import build_analysis_files
from evalbench.config import EVAL_ROOT


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--scores",
        type=Path,
        default=EVAL_ROOT / "artifacts" / "rubric" / "criterion_scores.jsonl",
    )
    parser.add_argument(
        "--output-root", type=Path, default=EVAL_ROOT / "artifacts"
    )
    args = parser.parse_args(argv)
    counts = build_analysis_files(args.scores, args.output_root)
    print(json.dumps(counts, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

