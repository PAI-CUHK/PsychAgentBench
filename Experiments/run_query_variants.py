#!/usr/bin/env python3
"""Run one personality-conditioned or paraphrase query-variant cell."""

from experiment_entrypoint import run_preset


if __name__ == "__main__":
    raise SystemExit(run_preset("query_variants"))
