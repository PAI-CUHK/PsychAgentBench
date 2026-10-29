# PsychiBench statistical analysis

This directory contains the reduced, reproducible analysis release. Historical
run directories, local package libraries, correction utilities and duplicate
exploratory scripts are intentionally excluded.

## Contents

- `data_prepare/`: frozen analysis inputs, including matched, coverage,
  query-variant, human-validation, PERSIST and WideSearch data.
- `pipeline/`: reproducible main and supplementary statistical analyses.
- `artifacts/`: generated audit files, tidy data, fitted models, statistics,
  manuscript-table sources, summaries and numerical model diagnostics.

The analysis never modifies files under `data_prepare/`.

## Requirements

R 4.4 or later is recommended. Install the R dependencies with:

```bash
Rscript data_analysis/requirements.R
```

Python 3.10 or later is used only to validate the frozen release inputs; that
step uses the standard library and has no additional package requirements.

## Run

From the repository root:

```bash
Rscript data_analysis/pipeline/run_all.R
```

The entry point first runs `validate_release_inputs.py`, which checks every
frozen input and regenerates a repository-relative SHA-256 manifest. The
pipeline then runs the primary model, joint context model, supplementary
Qwen/ICD/coverage analyses, human-validation ICC analysis and model-specific
context contrasts. Qwen outputs are separated into M1 (system factors), M2
(system factors plus stakeholder_role and task domain) and M3 (system factors plus
psychiatric category).
Every output is written beneath `data_analysis/artifacts/`. Timestamped run
directories include script snapshots, input hashes, package versions and model
diagnostics.

This directory does not generate manuscript figures. Figure rendering is kept
separately under `visualization/`.

Expected primary denominators are checked with hard stops: 564 condition rows,
2,256 model responses, 5,328 safety criterion scores, 2,208 helpfulness
responses, 2,160 clarity responses and 1,584 Epistemic calibration responses.
