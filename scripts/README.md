# Command-line scripts

Run commands from the repository root.

| Script | Purpose |
|---|---|
| `prepare_release_datasets.py` | Deterministically rebuild the four public JSONL datasets. |
| `validate_release_datasets.py` | Validate hashes, IDs, counts, order, and field exclusions. |
| `audit_release_safety.py` | Report possible secrets, absolute paths, notebook state, caches, and backups. |

The reviewed English rubric translations used by dataset preparation are stored
in `matched_english_criteria_translations.jsonl` and
`coverage_english_criteria_translations.jsonl`.

Executable model experiments live under `Experiments/`; this directory does
not contain a second experiment implementation.
