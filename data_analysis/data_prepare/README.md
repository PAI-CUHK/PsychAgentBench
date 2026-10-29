# Fixed analysis inputs

This directory is the fixed input boundary for the manuscript analyses and
figures. The release contains the frozen, validated files directly. The
workspace-specific staging script is intentionally not distributed because its
only purpose was to copy files from private archival locations. Dataset counts,
score ranges, transformations and hashes are documented in
`input_manifest.json`. Matched and
query-variant JSON records were harmonized by question number during staging:

- No. 4, Chinese and English: `Depressive Disorders`
- No. 59, Chinese and English: `Neurodevelopmental disorder`

The release manifest records repository-relative paths, file hashes, row counts
and the fixed validation checks used by the analysis entry points.

Pre-harmonization `.bak` files, workspace migration reports and the archived
PERSIST evaluation notebook are not required by any analysis or figure entry
point and are not distributed.

The staged inputs are organized as follows:

- `matched/`: the corrected 47-pair dataset; its `qwen_grades` field is the Qwen extension.
- `coverage_expansion/`: `Complex_unmatched_grades.json` and its construction audit.
- `variants/`: the audited query-variant dataset.
- `human_validation/`: three human annotators plus the aligned automated scores.
- `persist_transfer/eval/`: the complete PERSIST evaluation directory used here.
- `widesearch_transfer/`: WideSearch item-level results and the six-condition summary.

Analysis and figure entry points read these staged copies. The manifest is
deliberately portable and contains no private absolute paths.
