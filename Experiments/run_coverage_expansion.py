#!/usr/bin/env python3
"""Run one coverage-expansion experimental cell."""

from experiment_entrypoint import run_preset


if __name__ == "__main__":
    raise SystemExit(run_preset("coverage_expansion"))
