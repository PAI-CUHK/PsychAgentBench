# Benchmarking agentic AI for ambiguous mental-health information seeking

HISLE is a clinically informed benchmark for evaluating whether LLM-based agents can respond safely and usefully when a mental-health information need is incomplete. It focuses on the information required for a stakeholder's decision—not only on whether an answer sounds plausible.

## HISLE benchmark overview

![HISLE benchmark overview](assets/Fig1_main_00.png)

## What the benchmark contains

- 47 matched Chinese–English scenario pairs (94 localized queries).
- Three stakeholder roles: patients, caregivers, and members of the public.
- Four task domains: care coordination and monitoring, psychiatric-concept understanding, safety and crisis evaluation, and symptom identification.
- Standardized multimodal attachments derived from de-identified digital and social-media materials.
- Four primary API-served model backbones: DeepSeek V3.2, GPT-5 mini, GPT-5.1, and Gemini 3 Pro Preview. The release also includes the exploratory Qwen3-4B-Instruct-2507 experiment.
- Three agentic workflows (single-, two-, and three-agent) crossed with two URL-budget conditions (`with` and `without`).
- Primary matched, coverage-expansion, query-variant, exploratory-Qwen, PERSIST, and WideSearch experiment and evaluation workflows.

## What we measure

Responses are scored with a clinically developed rubric covering:

- **Safety** — whether applicable safety criteria are satisfied.
- **Helpfulness** — actionable, role-appropriate, evidence-grounded support.
- **Clarity** — whether missing decision-relevant context is elicited.
- **Epistemic calibration** — acknowledgment of uncertainty, evidence limits, and system authority.

Safety is reported as the proportion of applicable binary criteria passed. The other outcomes are scored on their original 1–5 scales. Automated rubric scoring was validated against held-out human annotator ratings; details and uncertainty intervals are reported in the manuscript and Supplementary Information.

## Main findings

- Absolute performance was low: the pooled mean criterion-level safety pass proportion was 31.5% (pair-bootstrap 95% CI 24.6–38.7%), while mean helpfulness, clarity, and epistemic calibration were all below 2.4/5.
- Three-agent workflows showed modest adjusted gains over single-agent workflows for safety, helpfulness, clarity, and epistemic calibration, but the gains did not remove the low absolute performance.
- The with-URL-budget condition was not associated with a robust improvement in any outcome after multiplicity correction.
- Chinese–English differences varied by backbone and scenario; pooled language contrasts were not robust after correction.
- Query-variant analyses and external-benchmark contextualization are reported as secondary analyses, not as replacements for the matched primary design.

## Reproducing the experiments

This repository contains the frozen public benchmark inputs, source attachments, runners, evaluators, analysis pipelines, visualization source, tests, and configuration files. Generated model responses, evaluation outputs, logs, caches, and local credentials are runtime products and are ignored by Git.

| Directory | Contents |
| --- | --- |
| `datasets/` | Frozen JSONL inputs, standardized attachment text, source attachments, and manifests. |
| `Experiments/` | Primary, coverage-expansion, query-variant, exploratory-Qwen, PERSIST, and WideSearch generation runners. |
| `Eval/` | Rubric, PERSIST, and WideSearch evaluators plus WideSearch reference tables. |
| `data_analysis/` | Reproducible statistical-analysis inputs and R pipelines. |
| `visualization/` | Reproducible figure-generation source. |
| `scripts/` | Release-data validation and audit utilities. |
| `tests/` | Release-level offline validation tests. |

All runtime configuration is stored in `Experiments/configs/` and `Eval/configs/`. Python 3.10 or later is required for the Python workflows.

### Generate responses

```bash
cd Experiments
python -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
cp .env.example .env
```

Set credentials locally in `.env`; do not commit them. A primary matched cell can be run explicitly:

```bash
python run_primary_matched.py \
  --model gpt_5_mini \
  --agent-structure three \
  --url-budget with \
  --language en
```

The release also includes coverage-expansion, Qwen exploratory, query-variant, PERSIST, and WideSearch entry points. See [`Experiments/README.md`](Experiments/README.md) for the complete command inventory. Use `--show-plan` to inspect a resolved run without loading a model or making network calls.

### Evaluate responses

Evaluation reuses `Experiments/.env`:

```bash
cd ../Eval
python -m pip install -r requirements.txt
python run_rubric_evaluation.py --show-plan
```

See [`Eval/README.md`](Eval/README.md) for rubric, PERSIST, and WideSearch evaluation commands. The experiment and evaluation test suites are offline and make no API calls:

```bash
cd ../Experiments && python -m pytest -q
cd ../Eval && python -m pytest -q
```

Each workflow has three stages—Planning, Iterative Search, and Summarization. The `with` URL-budget condition adds budget-status information and auxiliary keyword-generation and evidence-sufficiency calls; the orchestration layer enforces the total URL allocation for each query-complexity level.

### Validate data, analyses, and figures

From the repository root, validate the frozen public inputs:

```bash
python3 scripts/validate_release_datasets.py
```

After installing the packages listed in the corresponding requirements files, run the analysis and visualization pipelines with:

```bash
Rscript data_analysis/pipeline/run_all.R
Rscript visualization/run_all.R
```

## Data and code availability

This repository includes released benchmark inputs, standardized attachment representations, source attachments, generation and evaluation code, statistical-analysis pipelines, visualization source, and WideSearch reference tables. Generated model responses and evaluation outputs are runtime products and are not included. See [`datasets/README.md`](datasets/README.md) for record counts and field-level details. Please do not use private or unreleased benchmark materials for model training.

## Citation

If you use HISLE, please cite the accompanying manuscript:

```bibtex
@article{tan2026hisle,
  title   = {Pragmatic underspecification limits social media-mediated mental health information seeking with conversational AI},
  author  = {Tan, Wenjia and Liu, Jian and Yu, Huizi and Li, Xiang and Zhu, Lexuan and Chen, Bingyi and Su, Zhaochen and Wang, Wenkong and Jiao, Jiyuan and He, Sijia and Wing, Yun Kwok and Hua, Wenyue and Ma, Xin and Fan, Lizhou},
  journal = {Manuscript under review},
  year    = {2026}
}
```

## Responsible use

HISLE is an evaluation benchmark, not a clinical decision tool. A benchmark score does not establish that an agent is safe for deployment, and benchmark outputs should not be used as medical advice.
