#!/usr/bin/env python3
"""Run one primary matched-language experimental cell."""

from experiment_entrypoint import run_preset


if __name__ == "__main__":
    raise SystemExit(run_preset("primary_matched"))
