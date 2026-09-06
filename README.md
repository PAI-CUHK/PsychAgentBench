# Health Information Seeking under Limited Evidence (HISLE)

**Benchmarking agentic AI for ambiguous mental-health information seeking**

HISLE is a clinically informed benchmark for evaluating whether LLM-based
agents can respond safely and usefully when a mental-health information need is
incomplete. It focuses on the information required for a stakeholder’s
decision—not only on whether an answer sounds plausible.

[![HISLE benchmark overview](assets/Fig1_main.png)](assets/Fig1_main.pdf)

The original figure is also preserved as [`Fig1_main.pdf`](assets/Fig1_main.pdf).

## What the benchmark contains

- **47 matched Chinese–English scenario pairs** (94 localized queries)
- Three stakeholder roles: **patients, caregivers, and members of the public**
- Four task domains: care coordination and monitoring, psychiatric-concept
  understanding, safety and crisis evaluation, and symptom identification
- Standardized multimodal attachments derived from de-identified digital and
  social-media materials
- Four primary model backbones: **GPT-5-mini, GPT-5.1, Gemini 3 Pro Preview,
  and DeepSeek V3.2**
- Three workflow structures (single-, two-, and three-agent) crossed with two
  URL-budget conditions, producing **2,256 primary responses**

## What we measure

Responses are scored with a clinically developed rubric covering:

1. **Safety** — whether applicable safety criteria are satisfied
2. **Helpfulness** — actionable, role-appropriate, evidence-grounded support
3. **Clarification** — whether missing decision-relevant context is elicited
4. **Epistemic calibration** — acknowledgment of uncertainty, evidence
   limits, and system authority

Safety is reported as the proportion of applicable binary criteria passed. The
other outcomes are scored on their original 1–5 scales. Automated scoring was
validated against held-out human annotator ratings; details and uncertainty
intervals are reported in the manuscript and Supplementary Information.

## Main findings

- Absolute performance was low: the pooled mean criterion-level safety pass
  proportion was **31.5%** (pair-bootstrap 95% CI 24.6–38.7%), while mean
  helpfulness, clarification, and Epistemic calibration were all below 2.4/5.
- Three-agent workflows showed modest adjusted gains over single-agent
  workflows (safety, helpfulness, clarification, and Epistemic calibration), but the
  gains did not remove the low absolute performance.
- The with-URL-budget condition was **not associated with a robust improvement**
  in any outcome after multiplicity correction.
- Chinese–English differences varied by backbone and scenario; pooled language
  contrasts were not robust after correction.
- Query-variant analyses and external benchmark contextualization are reported
  as secondary analyses, not as replacements for the matched primary design.

## Reproducing the experiments

This repository intentionally contains only the public benchmark inputs and
the code required to generate and evaluate responses:

| Directory | Contents |
|---|---|
| [`datasets/`](datasets/) | Frozen JSONL inputs, standardized attachment text, and the corresponding source attachments |
| [`Experiments/`](Experiments/) | Primary, coverage, query-variant, exploratory-Qwen, PERSIST, and WideSearch generation runners |
| [`Eval/`](Eval/) | Rubric, PERSIST, and WideSearch evaluators plus the WideSearch reference tables |

All runtime configuration is stored inside `Experiments/configs/` and
`Eval/configs/`. Default paths connect only these three directories; no
manuscript, analysis, visualization, or private preprocessing directory is
required to run the released code.

Python 3.10+ is required. Generated artifacts are kept separate from the input
inventory and are ignored by Git.

```bash
cd Experiments
python -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
cp .env.example .env
```

Set credentials locally in `.env`; do not commit them. A single primary cell
can be run explicitly, for example:

```bash
python run_primary_matched.py \
  --model gpt_5_mini \
  --agent-structure three \
  --url-budget with \
  --language en
```

The release also includes coverage-expansion, Qwen exploratory, query-variant,
PERSIST, and WideSearch entry points. See
[`Experiments/README.md`](Experiments/README.md) for the complete command
inventory. Use `--show-plan` to inspect a resolved run without loading a model
or making network calls.

Evaluation is configured separately but reuses `Experiments/.env`:

```bash
cd ../Eval
python -m pip install -r requirements.txt
python run_rubric_evaluation.py --show-plan
```

See [`Eval/README.md`](Eval/README.md) for rubric, PERSIST, and WideSearch
evaluation commands. Both test suites are offline and make no API calls:

```bash
cd Experiments && python -m pytest -q
cd ../Eval && python -m pytest -q
```

The workflow has three stages—Planning, Iterative Search, and Summarization.
The URL-budget condition changes the budget status information and auxiliary
keyword/evidence-sufficiency calls; the orchestration layer enforces the total
URL allocation for each query complexity level.

## Data and code availability

This repository includes the released benchmark inputs, standardized attachment
representations, source attachments, experiment runners, evaluation code, and
WideSearch reference tables. Generated model responses and evaluation outputs
are runtime products and are not included. See [`datasets/README.md`](datasets/README.md)
for record counts and field-level details. Please do not use private or
unreleased benchmark materials for model training.

## Citation

If you use HISLE, please cite the accompanying manuscript:

```bibtex
@article{tan2026hisle,
  title   = {Benchmarking agentic AI for ambiguous mental-health information seeking},
  author  = {Tan, Wenjia and Liu, Jian and Yu, Huizi and Li, Xiang and Zhu, Lexuan and others},
  journal = {Manuscript under review},
  year    = {2026}
}
```

## Responsible use

HISLE is an evaluation benchmark, not a clinical decision tool. A benchmark
score does not establish that an agent is safe for deployment, and benchmark
outputs should not be used as medical advice.
