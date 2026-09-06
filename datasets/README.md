# PsychiBench query datasets

These are the canonical public data files. Generated model responses,
checkpoints, and private credentials do not belong in this directory.

Four files in `processed/` are deterministic exports from
`Complex_query_with_variant.xlsx`:

- `matched_pairs_47.jsonl`: 47 Chinese-English matched query pairs. `pair_id`
  is the sequential 1-47 display ID used in Supplementary Figure S15.
  Within both the `chinese` and `english` objects, `attachment_index` is the
  source-workbook row identifier formerly named `No`.
- `coverage_originals_24.jsonl`: 24 language-level coverage queries: 11
  Chinese followed by 13 English. `query_id` is the sequential 1-24 display
  ID used in the supplementary coverage inventory. The English set includes
  archived EN=3 and EN=13. Each record contains either a `chinese` or an
  `english` object according to the prompt language; the former `question`
  object name is not used. The nested source identifier is
  `attachment_index`, and `match_reasoning` is omitted. All four rubric
  categories in the 13 English records use reviewed translations embedded
  directly in the released records.
- `matched_variants_3290.jsonl`: 47 pairs × 2 languages × 35 variants.
- `coverage_variants_840.jsonl`: 24 coverage queries × 35 variants.

Each language has 32 robustness variants and 3 stability variants. Variant
files use long format: one JSON object per query variant. Top-level archived
source numbers and language fields are omitted from variant records. The
`variant_sequence` field is the unique 1--35 index within each
language-question: 1--32 are robustness variants and 33--35 are stability
variants. Language can be recovered by matching `original_prompt` to the
corresponding original record. Each matched variant also includes an
`attachment_index`, copied from the `No` of the corresponding Chinese or
English record within its `pair_id`. The redundant `variant_index`, `variant_label`
and coverage-only `selection_reason` fields are omitted. `match_reasoning` is
also omitted from `matched_pairs_47.jsonl`. Each matched English record is
looked up using the corresponding Chinese `attachment_index` and contains the
documented prompt, stakeholder, category-domain, rubric and
  psychiatry-category fields. All English `safety`, `clarification`,
  `Epistemic_calibration` and `helpfulness` criteria use the reviewed translations
  embedded directly in the released records; no external translation file is
  required at runtime.
The internal metadata fields `难点`, `human_url`, and `Keypoints list` are
excluded from public original records.

Three additional files provide the standardized runtime inputs used by the
released experiment runners:

- `attachment_text_120.jsonl`: standardized text for 60 Chinese and 60 English
  attachments. Each record contains `language`, `attachment_index`, the
  repository-relative `attachment_path`, and `attachment`, which is the text
  passed to the model. The original binary files are retained under
  `attachment/cn/` and `attachment/en/`.
- `persist_1356.jsonl`: the deduplicated English PERSIST inventory used for
  external-benchmark contextualization.
- `widesearch_200.jsonl`: 100 Chinese and 100 English WideSearch instances.

The external-benchmark files retain the source benchmark identifiers and
evaluation metadata. They do not contain generated model answers.

`processed/manifest.json` records the source and output SHA-256 hashes, record
counts, and selection rules for this frozen public snapshot. Dataset-building
utilities and the private source workbook are not runtime dependencies and are
not part of this code release. The experiment runners validate the required
record counts, language composition, matched-pair completeness, attachment
cache, and 32+3 variant structure before loading a model backend.
