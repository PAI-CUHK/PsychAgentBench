# PsychiBench evaluation pipeline

This directory contains the release implementation used to convert generated
responses in `../Experiments/artifacts/` into criterion-level scores and
analysis-ready data. Evaluation products are append-only and resumable. Each
response receives one rubric-judge call, as specified in the manuscript. If the
API call fails or the returned JSON cannot be parsed, all applicable criteria
for that response are recorded as zero and the error is retained in the score
record for auditability.

## Evaluation inventory

| Entry point | Inputs | Evaluation procedure | Judge |
|---|---|---|---|
| `run_rubric_evaluation.py` | Primary matched, coverage expansion, Qwen exploratory and query-variant responses | Question-specific safety, clarification, Epistemic calibration and helpfulness criteria | Claude Haiku 4.5 (`claude-haiku-4-5-20251001`) |
| `run_persist_evaluation.py` | PERSIST responses | Published response-category classification | Claude 3.5 Sonnet (`claude-3-5-sonnet-20241022`) |
| `run_widesearch_evaluation.py` | WideSearch tables | Strict success, row-level F1, item-level F1, precision and recall | GPT-4.1 for semantic-match rubric cells |

The four-dimension prompt in `evalbench/rubric.py` reproduces the system and
user-message templates reported in the Supplementary Methods. All applicable
dimensions for one response are scored in one judge call. Safety criteria are
binary; all other criteria use the strict 1--5 scale. Rubric text is read from
the dataset fields `safety`, `clarification`, `Epistemic_calibration` and
`helpfulness`. Query variants inherit the rubric and question-level metadata of
their matched original through `pair_id` and language.

## Environment and installation

The evaluator deliberately reuses `../Experiments/.env`; no second credential
file is maintained. Configure the existing environment file as described in
`../Experiments/README.md`:

```dotenv
PSYCHIBENCH_API_KEY=
PSYCHIBENCH_API_BASE_URL=
```

The API must expose the three judge model identifiers configured in
`configs/evaluation.yaml`. Generation and evaluation use the same
OpenAI-compatible client and environment-variable names. Evaluation-only
dependencies can be installed without the local-Qwen and attachment-processing
packages required by the generation pipeline:

```bash
cd Eval
python -m pip install -r requirements.txt
```

Model identifiers, temperatures, output-token limits, retry bounds and request
timeouts are frozen in `configs/evaluation.yaml`. No API key or endpoint is
stored in source code or YAML.

## Running the evaluations

Inspect resolved inputs without making an API call:

```bash
python run_rubric_evaluation.py --show-plan
python run_persist_evaluation.py --show-plan
python run_widesearch_evaluation.py --show-plan
```

Run the four-dimension judge for all non-OOD experiment families:

```bash
python run_rubric_evaluation.py
```

One family may be selected with `--family primary_matched`,
`coverage_expansion`, `qwen_exploratory` or `query_variants`. `--limit N`
supports a small end-to-end diagnostic run. Re-running the command skips
completed evaluation identifiers.

Run the external-task evaluators separately:

```bash
python run_persist_evaluation.py
python run_widesearch_evaluation.py
```

WideSearch uses the 200 released reference tables in
`reference/widesearch_gold/`. Semantic rubric cells require GPT-4.1. The
`--allow-fuzzy-fallback` option exists only for offline diagnostics and must not
be used to reproduce the reported results.

## Outputs

Runtime products are written below `artifacts/`:

```text
artifacts/
├── rubric/
│   ├── criterion_scores.jsonl
│   └── criterion_scores.failures.jsonl
├── matched/Complex_grades_summarize.json
├── coverage_expansion/Complex_unmatched_grades.json
├── variants/stability_robustness_grades_summarize.json
├── persist/eval/
│   ├── eval_<agent-structure>_<URL-budget>.jsonl
│   └── summary.csv
└── widesearch/
    ├── instance_scores_<agent-structure>_<URL-budget>.jsonl
    ├── widesearch_evaluation_results.json
    └── widesearch_evaluation_summary.csv
```

The three JSON arrays produced from rubric scores use the established analysis
field names (`deepseekv32_grades`, `gpt5mini_grades`, `gpt51_grades`,
`gemini_grades` and `qwen_grades`). Qwen scores are merged into the same
question-by-condition rows as the four API-served models. URL-count fields such
as `gpt5mini_url`, `human_url` or corresponding model-specific URL fields are
not generated.

To rebuild only the analysis arrays from an existing criterion-score log:

```bash
python build_analysis_inputs.py
```

Expected complete row counts are 564 matched rows (47 pairs × two languages ×
six workflow conditions), 144 coverage-expansion rows (24 queries × six
conditions) and 19,740 variant rows (3,290 variants × six conditions).

## Reproducibility and audit behavior

- Completed results are appended one JSON object per line and are resumable.
- A malformed JSON response or out-of-range score is recorded as zero for all
  applicable criteria in the one-shot rubric call; missing criteria are padded
  with zero and excess criteria are discarded.
- Input or transport failures in the resumable evaluation families remain
  auditable in sibling `*.failures.jsonl` files; rubric-judge failures are
  retained in the completed score record with `score_status` and
  `evaluation_error`.
- The raw score log records the source artifact, model, experimental condition,
  rubric denominators and judge-model identifier.
- PERSIST and WideSearch summaries are regenerated deterministically from their
  per-example checkpoint files.
- The two archived PERSIST generation failures remain generation failures and
  are not present in the evaluation denominator.

The offline test suite performs no API calls:

```bash
python -m pytest -q
```
