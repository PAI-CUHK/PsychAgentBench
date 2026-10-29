# HISLE reproducible analysis pipeline

Run from the project root:

```sh
Rscript data_analysis/pipeline/run_all.R
```

The pipeline never modifies the input JSON. It creates timestamped run directories beneath `data_analysis/artifacts/`, snapshots the scripts used for each run, and writes audit trails, tidy data, fitted models, statistics, manuscript-table sources and numerical diagnostics.

The fixed release inputs are already present under `data_analysis/data_prepare`.
Main analyses use the staged corrected matched JSON and its four primary model
fields; Qwen is added only in its separate supplementary analysis, and Claude
is excluded. Coverage-expansion summaries use the staged
`Complex_unmatched_grades.json` rather than reselecting records from the matched
file.

To run the joint context-focused mixed-effects analysis:

```sh
Rscript data_analysis/pipeline/04_context_mixed_effects.R
```

To reproduce the human-validation ICC analysis directly from the four frozen
criterion-level JSONL files under `data_prepare/human_validation/`:

```sh
Rscript data_analysis/pipeline/05_human_validation.R
```

To add model-specific versions of the core context contrasts:

```sh
Rscript data_analysis/pipeline/07_model_specific_context_contrasts.R
```

Manuscript figures are generated only by the separate `visualization/`
pipeline.
