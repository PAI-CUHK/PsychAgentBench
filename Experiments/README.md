# PsychiBench experiment runners

This directory contains the release implementation for the experiment
families reported in PsychiBench. Main-study entry points run one explicitly
selected model × agent-structure × URL-budget cell. The two external-benchmark
experiments have separate input validation and six-condition routing under
`ood/`. Runtime products are routed to a canonical language and experiment
directory under `artifacts/`.

The public interface uses descriptive experiment names. Archived notebook
labels such as `E1a` and `E3b` are not used.

## Experiment inventory

| Script | Model backbone(s) | Input | Chinese | English |
|---|---|---|---:|---:|
| `run_primary_matched.py` | Four API-served models | 47 matched pairs | 47 | 47 |
| `run_coverage_expansion.py` | Four API-served models | 24 coverage-expansion originals | 11 | 13 |
| `run_qwen_exploratory.py` | Qwen3-4B-Instruct-2507 | 47 matched pairs | 47 | 47 |
| `run_query_variants.py` | GPT-5 mini | 3,290 matched-query variants | 1,645 | 1,645 |
| `ood/run_persist.py` | GPT-5 mini | PERSIST | — | 1,356 |
| `ood/run_widesearch.py` | GPT-5 mini | WideSearch | 100 | 100 |

Every family crosses the single-, two- and three-agent structures with the
`with` and `without` URL-budget conditions. The primary and coverage-expansion
experiments use DeepSeek V3.2, GPT-5 mini, GPT-5.1 and Gemini 3 Pro Preview.
Qwen is confined to the exploratory experiment and is loaded from
`Qwen/Qwen3-4B-Instruct-2507` at revision `cdbee75`. See `ood/README.md` for
the PERSIST and WideSearch input semantics and commands that resolve all six
OOD conditions at once.

In the archived PERSIST run, two generations in the two-agent, with-URL-budget
condition failed before final-answer synthesis and were excluded from the
reported analysis. The released input inventory retains all 1,356 instances so
that failures remain auditable and can be rerun.

## Agent workflows

All workflows contain Planning, Iterative Search and Summarization. Agent
agentic workflow changes only the ownership and handoff boundaries of those stages:

| Agentic workflow | Stage allocation |
|---|---|
| Single | One agent class performs all three stages |
| Two | Agent 1 performs Planning and Iterative Search; Agent 2 performs Summarization |
| Three | Separate agent classes perform Planning, Iterative Search and Summarization |

Both URL-budget conditions use search-continuation decisions. The `with`
condition additionally exposes the running budget and uses keyword-generation
and evidence-sufficiency calls. The `without` condition omits those additions.
Planning classifies each task as simple, medium or complex; the orchestration
layer then enforces total URL allowances of 100, 150 or 200, respectively,
irrespective of a model-reported numeric allowance.

Stage-specific temperatures and output-token limits are resolved by language
and agentic workflow from `configs/experiments.yaml`. These profiles reproduce
Supplementary Table S1. All calls use temperature 0.1 except final synthesis
(0.3); final synthesis is limited to 2,000 output tokens. Keyword-generation
and evidence-sufficiency calls, when used, are limited to 100 and 10 output
tokens, respectively.

## Standardized attachment input

The model input distinguishes the original file from the text actually passed
to the workflow:

```text
question.attachment_path = repository-relative path to the original file
question.attachment      = standardized attachment text used in the experiment
```

`../datasets/processed/attachment_text_120.jsonl` contains one record for each
of the 60 Chinese and 60 English attachments. Runners read this cache directly;
they do not repeat OCR, PDF extraction or audio transcription. Each output
record therefore preserves `attachment_index`, `attachment_path` and
`attachment` alongside the prompt. The standardized text is supplied to
Planning, Iterative Search and final Summarization; the original binary file is
retained for provenance but is not re-read during generation.

`psychibench_experiments/attachments.py` retains the image, PDF, audio and text
extraction utilities used to construct standardized attachment text. These
utilities document preprocessing and support future cache construction, but
the released experiment runners deliberately consume only the frozen cache so
that reruns cannot silently change after OCR or transcription-library updates.

Before a model backend is loaded, the runners enforce the manuscript input
contracts: 47 complete matched pairs, 24 coverage-expansion queries split into
11 Chinese and 13 English records, or 3,290 variants comprising 32
Presentation-profile and three paraphrase variants for each of the 94 seed
queries. The attachment-text cache must contain indices 1--60 in each
language. These checks validate inventory and standardized text; they do not
perform attachment extraction.

## Installation and credentials

Python 3.10 or later is required.

```bash
cd Experiments
python -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
cp .env.example .env
```

Enter local credentials in `.env`:

```dotenv
PSYCHIBENCH_API_KEY=
PSYCHIBENCH_API_BASE_URL=
NCBI_API_KEY=
QWEN_MODEL_PATH=
```

No credential is stored in YAML or Python source. `NCBI_API_KEY` is optional.
`QWEN_MODEL_PATH` may point to an existing local snapshot; when empty, the
pinned Hugging Face revision is loaded. `.env` is ignored by Git.

## Running a cell

The model, agentic workflow, iterative-search configuration and language are selected
explicitly. For example:

```bash
python run_primary_matched.py \
  --model gpt_5_mini \
  --agent-structure two \
  --url-budget with \
  --language en
```

```bash
python run_coverage_expansion.py \
  --model deepseek_v3_2 \
  --agent-structure three \
  --url-budget without \
  --language cn
```

Fixed-backbone experiments omit `--model`:

```bash
python run_qwen_exploratory.py \
  --agent-structure single \
  --url-budget with \
  --language en

python run_query_variants.py \
  --agent-structure three \
  --url-budget without \
  --language cn

python ood/run_persist.py \
  --agent-structure two \
  --url-budget with

python ood/run_widesearch.py \
  --agent-structure three \
  --url-budget without
```

WideSearch defaults to both its Chinese and English partitions. Both OOD
entry points accept `--all-conditions` to resolve the complete three-agent-
structure × two-URL-budget matrix.

After the initial Qwen runs, pending failed single-agent items from the
with-URL-budget condition can be regenerated with the targeted recovery limits
reported in the Supplementary Methods. The recovery profile automatically
selects at most the reported twenty pending items; do not combine it with a
different `--limit`:

```bash
python run_qwen_exploratory.py \
  --agent-structure single \
  --url-budget with \
  --language en \
  --recovery-profile qwen_single_with
```

The recovery profile changes only the planning, search-continuation and final
output limits to 8,000, 5,000 and 6,000 tokens. Because completed identifiers
are skipped, the command processes only items still pending in that cell, up to
twenty items.

Add `--show-plan` to inspect the resolved model, input and output without
loading ToolUniverse or calling a model. `--input` and `--output` may override
the release defaults, and `--limit N` restricts a diagnostic run.

Outputs are append-only JSONL. Completed question identifiers are skipped when
a cell is resumed, and the runner refuses to append to a file belonging to a
different model or experimental condition. A failed generation is written to
a sibling `*.failures.jsonl` audit file rather than the analysis-ready output;
it therefore remains eligible for a later rerun.

Model calls, tool timeouts, tool failures and invalid structured responses use
one application-level policy of an initial attempt plus up to three retries.
If Planning remains invalid, the item is routed to the failure audit file. If
a search-continuation decision remains invalid, retrieval stops and final
synthesis proceeds from evidence obtained in earlier rounds. Tool failures and
retry errors are retained in the per-round audit trail. Any additional
transport-level retry performed internally by the API client or gateway is not
part of this application-level count.

## Artifact layout

Generated files are ignored by Git; `.gitkeep` files retain the release
structure:

```text
artifacts/
├── CN/
│   ├── 01_primary_matched/
│   ├── 02_coverage_expansion/
│   ├── 03_qwen_exploratory/
│   ├── 04_query_variants/
│   └── 06_widesearch/
└── EN/
    ├── 01_primary_matched/
    ├── 02_coverage_expansion/
    ├── 03_qwen_exploratory/
    ├── 04_query_variants/
    ├── 05_persist/
    └── 06_widesearch/
```

Within an experiment directory, filenames take the form
`<model>__<agent-structure>__<url-budget>.jsonl`.

## Implementation map

- `experiment_entrypoint.py`: experiment registry and artifact routing.
- `ood/`: PERSIST and WideSearch input validation and six-condition routing.
- `run_experiment.py`: low-level runner for one experimental cell.
- `psychibench_experiments/experiment.py`: workflow stages and agent classes.
- `psychibench_experiments/attachment_cache.py`: standardized attachment lookup.
- `psychibench_experiments/attachments.py`: preprocessing utilities used to create standardized attachment text; not called during frozen-cache experiment runs.
- `psychibench_experiments/io_utils.py`: dataset adapters and manuscript input-contract checks.
- `psychibench_experiments/api_backend.py`: four OpenAI-compatible API models.
- `psychibench_experiments/qwen_backend.py`: local Hugging Face inference.
- `psychibench_experiments/tool_calls.py`: ToolUniverse retrieval calls.
- `psychibench_experiments/prompts.py`: medical and WideSearch synthesis profiles.
- `configs/`: model registry, decoding settings and condition logic.

The test suite uses fake model and retrieval backends and performs no network
calls:

```bash
python -m pytest -q
```
