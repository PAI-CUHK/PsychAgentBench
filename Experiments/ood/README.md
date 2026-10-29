# Out-of-domain experiments

This directory contains the GPT-5 mini PERSIST and WideSearch experiments.
Their benchmark-specific input logic is kept separate from the matched-pair,
coverage-expansion, Qwen and query-variant entry points in the parent directory.
Both OOD experiments use the same tested HISLE Planning, Iterative Search and
Summarization engine as the main experiments.

Generation temperatures and output-token limits are read from
`../configs/experiments.yaml`, the configuration corresponding to
Supplementary Table S1. Retrieval follows the manuscript specification: the
model-planned number of rounds is not capped by an additional hidden limit;
TRIP and OpenAlex receive the documented `query` and `limit` fields; and tool
results are not shortened by an undisclosed character-level truncation.

## Six experimental conditions

Each benchmark crosses all three agentic workflows with both retrieval
conditions. These are six workflow conditions, not six datasets:

| Agentic workflow | State-informed retrieval | Baseline retrieval |
|---|---:|---:|
| Single agent | yes | yes |
| Two agents | yes | yes |
| Three agents | yes | yes |

Run one condition:

```bash
cd Experiments
python ood/run_persist.py \
  --agent-structure two \
  --url-budget with

python ood/run_widesearch.py \
  --agent-structure three \
  --url-budget without
```

Run or inspect all six conditions:

```bash
python ood/run_persist.py --all-conditions --show-plan
python ood/run_widesearch.py --all-conditions --show-plan
```

Remove `--show-plan` to call the model. PERSIST runs 1,356 English questions
per condition. WideSearch defaults to both language partitions—100 Chinese and
100 English questions per condition—so `--all-conditions` resolves six
workflow conditions and twelve language-specific execution cells. Use
`--language cn` or `--language en` only when resuming one partition.

## Benchmark-specific inputs

PERSIST reads `../datasets/processed/persist_1356.jsonl`. The normalized input
retains `example_id`, `problem`, `problem_category`, `system_prompt`, and other
source metadata. In the archived six PERSIST notebooks, `system_prompt` was
read and preserved in each output record but only `problem` was passed to the
HISLE workflow. The released runner intentionally reproduces that behavior.

WideSearch reads `../datasets/processed/widesearch_200.jsonl`. It uses
`instance_id` as the identifier, `query` as the model task, and `language` to
select the Chinese or English partition. The source `evaluation` specification
is retained as output metadata but is not exposed to generation. WideSearch
uses its language-specific table-synthesis prompt in the final stage.

The OOD entry point validates these schemas and identifier uniqueness before
generation. It also requires the manuscript denominators: 1,356 PERSIST
records and 200 WideSearch records, split evenly between Chinese and English.
Input and output paths displayed in plans are repository-relative; credentials
are loaded only from `Experiments/.env`.

## Outputs

Outputs remain in the canonical artifact tree used by the evaluation scripts:

```text
Experiments/artifacts/
├── CN/06_widesearch/
└── EN/
    ├── 05_persist/
    └── 06_widesearch/
```

Each file is named
`gpt_5_mini__<single|two|three>__<with|without>.jsonl`. This yields six files
for PERSIST and six files in each WideSearch language partition. Files are
append-only and resumable; failures are written to sibling audit files.
