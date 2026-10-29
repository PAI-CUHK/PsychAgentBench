source(file.path("data_analysis", "pipeline", "00_common.R"))

SUPP_ROOT <- file.path(OUTPUT_ROOT, "supplementary")
run_dir <- make_run_dirs(SUPP_ROOT, c(
  "00_audit",
  "02_clinical_context/icd_category",
  "03_qwen_case_study/M1_system",
  "03_qwen_case_study/M2_context",
  "03_qwen_case_study/M3_icd",
  "04_coverage_expansion",
  "05_manuscript_tables",
  "07_models",
  "08_diagnostics",
  "09_scripts"
))
audit_dir <- file.path(run_dir, "00_audit")
make_manifest(run_dir, "supplementary")
copy_pipeline_snapshot(file.path(run_dir, "09_scripts"))

clean <- read_and_clean_json(
  audit_dir, c(PRIMARY_MODEL_FIELDS, "qwen_grades")
)
records <- clean$records
primary_idx <- which(vapply(records, is_primary_record, logical(1)))
primary <- tidy_records(records, primary_idx, PRIMARY_MODEL_FIELDS)
validate_primary_counts(records, primary, audit_dir)
write_csv_safe(
  missingness_table(primary$response),
  file.path(audit_dir, "missingness_by_model_rubric.csv")
)

# M2 for the four primary backbones is produced once by the joint-context script.
context_latest_path <- file.path(
  OUTPUT_ROOT, "context_mixed_effects", "latest_run.json"
)
if (!file.exists(context_latest_path)) {
  stop("Joint context model must be run before supplementary analysis.")
}
context_run <- jsonlite::fromJSON(context_latest_path)$run_directory
joint_omnibus <- utils::read.csv(file.path(
  context_run, "03_statistics", "joint_context_omnibus_tests.csv"
))
joint_marginal <- utils::read.csv(file.path(
  context_run, "03_statistics", "joint_context_adjusted_levels.csv"
))
joint_contrasts <- utils::read.csv(file.path(
  context_run, "03_statistics", "joint_context_contrasts.csv"
))

# Four-backbone M3: M1 system factors plus the harmonized ICD category.
icd_factor <- "psychiatric_category"
primary_m3_fits <- fit_models(
  primary$safety, primary$response,
  file.path(run_dir, "07_models"), file.path(run_dir, "08_diagnostics"),
  extra_factor = icd_factor, prefix = "primary_M3_icd"
)
primary_m3_omnibus <- get_omnibus(
  primary_m3_fits, icd_factor, "primary_M3_icd"
)
primary_m3_estimates <- dplyr::bind_rows(lapply(
  names(primary_m3_fits),
  function(outcome) emm_for_factor(
    primary_m3_fits[[outcome]], outcome, icd_factor
  )
))

icd_counts_response <- primary$response |>
  dplyr::group_by(.data[[icd_factor]]) |>
  dplyr::summarise(
    matched_pairs = dplyr::n_distinct(pair_id),
    language_queries = dplyr::n_distinct(query_id),
    responses = dplyr::n(),
    .groups = "drop"
  )
names(icd_counts_response)[1] <- icd_factor
icd_counts_safety <- primary$safety |>
  dplyr::group_by(.data[[icd_factor]]) |>
  dplyr::summarise(
    safety_criteria = sum(!is.na(safety_pass)), .groups = "drop"
  )
names(icd_counts_safety)[1] <- icd_factor
icd_counts <- dplyr::left_join(
  icd_counts_response, icd_counts_safety, by = icd_factor
)
write_csv_safe(
  primary_m3_omnibus,
  file.path(run_dir, "02_clinical_context", "icd_category", "omnibus_tests.csv")
)
write_csv_safe(
  primary_m3_estimates,
  file.path(run_dir, "02_clinical_context", "icd_category", "adjusted_estimates.csv")
)
write_csv_safe(
  icd_counts,
  file.path(run_dir, "02_clinical_context", "icd_category", "category_sample_counts.csv")
)

# Qwen is modeled separately under the same hierarchy used for the primary set.
qwen <- tidy_records(records, primary_idx, "qwen_grades")
qwen_desc <- observed_descriptives(qwen$safety, qwen$response)
system_factors <- c("language", "agentic_workflow", "retrieval_condition")
context_factors <- c("stakeholder_role", "task_domain")

# M1 answers the system-factor questions.
qwen_m1_fits <- fit_models(
  qwen$safety, qwen$response,
  file.path(run_dir, "07_models"), file.path(run_dir, "08_diagnostics"),
  include_model = FALSE, prefix = "qwen_M1_system"
)
qwen_m1_omnibus <- get_omnibus(
  qwen_m1_fits, system_factors, "qwen_M1_system"
)
qwen_m1_estimates <- collect_estimates(
  qwen_m1_fits, system_factors, "full"
)

# M2 adds stakeholder role and task domain to M1.
qwen_m2_fits <- fit_models(
  qwen$safety, qwen$response,
  file.path(run_dir, "07_models"), file.path(run_dir, "08_diagnostics"),
  include_model = FALSE, extra_factor = context_factors,
  prefix = "qwen_M2_context"
)
qwen_m2_omnibus <- get_omnibus(
  qwen_m2_fits, c(system_factors, context_factors), "qwen_M2_context"
)
qwen_m2_estimates <- collect_estimates(
  qwen_m2_fits, c(system_factors, context_factors), "full"
)

# M3 replaces the two M2 context covariates with the harmonized ICD category.
qwen_m3_fits <- fit_models(
  qwen$safety, qwen$response,
  file.path(run_dir, "07_models"), file.path(run_dir, "08_diagnostics"),
  include_model = FALSE, extra_factor = icd_factor,
  prefix = "qwen_M3_icd"
)
qwen_m3_omnibus <- get_omnibus(
  qwen_m3_fits, c(system_factors, icd_factor), "qwen_M3_icd"
)
qwen_m3_estimates <- collect_estimates(
  qwen_m3_fits, c(system_factors, icd_factor), "full"
)

qwen_table_s2_omnibus <- dplyr::bind_rows(
  dplyr::mutate(qwen_m1_omnibus, model_family = "M1") |>
    dplyr::filter(factor %in% system_factors),
  dplyr::mutate(qwen_m2_omnibus, model_family = "M2") |>
    dplyr::filter(factor %in% context_factors),
  dplyr::mutate(qwen_m3_omnibus, model_family = "M3") |>
    dplyr::filter(factor == icd_factor)
)

qwen_id <- c(
  "No", "language", "agentic_workflow", "retrieval_condition", "stakeholder_role",
  "task_domain", "psychiatric_category"
)
qwen_safety_scores <- qwen$safety |>
  dplyr::group_by(dplyr::across(dplyr::all_of(qwen_id))) |>
  dplyr::summarise(score = 100 * mean(safety_pass), .groups = "drop") |>
  dplyr::mutate(dimension = "safety")
qwen_response_scores <- qwen$response |>
  dplyr::select(
    dplyr::all_of(qwen_id), helpfulness = helpfulness_mean,
    clarity = clarity_mean, epistemic_calibration = epistemic_calibration_mean
  ) |>
  tidyr::pivot_longer(
    c("helpfulness", "clarity", "epistemic_calibration"),
    names_to = "dimension", values_to = "score"
  ) |>
  dplyr::filter(!is.na(score))
qwen_score_long <- dplyr::bind_rows(
  qwen_safety_scores, qwen_response_scores
) |>
  dplyr::mutate(model = "Qwen3-4B")

write_csv_safe(
  qwen_desc,
  file.path(run_dir, "03_qwen_case_study", "qwen_descriptive.csv")
)
write_csv_safe(
  qwen_score_long,
  file.path(run_dir, "03_qwen_case_study", "matched_scores_long_qwen.csv")
)
write_csv_safe(
  qwen_table_s2_omnibus,
  file.path(run_dir, "03_qwen_case_study", "qwen_table_S2_omnibus_source.csv")
)

write_qwen_family <- function(directory, omnibus, estimates) {
  write_csv_safe(omnibus, file.path(directory, "omnibus_tests.csv"))
  write_csv_safe(estimates$marginal, file.path(directory, "adjusted_estimates.csv"))
  write_csv_safe(estimates$contrasts, file.path(directory, "adjusted_contrasts.csv"))
}
write_qwen_family(
  file.path(run_dir, "03_qwen_case_study", "M1_system"),
  qwen_m1_omnibus, qwen_m1_estimates
)
write_qwen_family(
  file.path(run_dir, "03_qwen_case_study", "M2_context"),
  qwen_m2_omnibus, qwen_m2_estimates
)
write_qwen_family(
  file.path(run_dir, "03_qwen_case_study", "M3_icd"),
  qwen_m3_omnibus, qwen_m3_estimates
)

# Coverage expansion remains descriptive because language and scenario are confounded.
unmatched_clean <- read_and_clean_json(
  audit_dir,
  model_fields = PRIMARY_MODEL_FIELDS,
  input_json = UNMATCHED_INPUT_JSON,
  audit_prefix = "coverage_"
)
unmatched_records <- unmatched_clean$records
if (!all(vapply(unmatched_records, is_unmatched_record, logical(1)))) {
  stop("The frozen coverage input contains a record outside the coverage rule.")
}
unmatched <- tidy_records(
  unmatched_records, seq_along(unmatched_records), PRIMARY_MODEL_FIELDS
)
unmatched_check <- data.frame(
  metric = c("language_queries", "condition_rows", "responses"),
  expected = c(24, 144, 576),
  observed = c(
    length(unique(unmatched$response$query_id)),
    length(unmatched_records), nrow(unmatched$response)
  )
)
unmatched_check$match <- unmatched_check$expected == unmatched_check$observed
if (!all(unmatched_check$match)) stop("Coverage subset failed expected counts.")
unmatched_desc <- observed_descriptives(unmatched$safety, unmatched$response)
unmatched_language <- dplyr::bind_rows(lapply(
  levels(unmatched$response$language),
  function(language_value) {
    value <- observed_descriptives(
      unmatched$safety[unmatched$safety$language == language_value, ],
      unmatched$response[unmatched$response$language == language_value, ]
    )
    value$language <- language_value
    value
  }
))
write_csv_safe(
  unmatched_check,
  file.path(run_dir, "04_coverage_expansion", "subset_count_check.csv")
)
write_csv_safe(
  unmatched_desc,
  file.path(run_dir, "04_coverage_expansion", "outcomes_by_model.csv")
)
write_csv_safe(
  unmatched_language,
  file.path(run_dir, "04_coverage_expansion", "outcomes_by_language_and_model.csv")
)
write_csv_safe(
  missingness_table(unmatched$response),
  file.path(run_dir, "04_coverage_expansion", "outcome_missingness.csv")
)

# Manuscript-ready Qwen tables. Long-form CSVs are retained as the exact sources.
m1_table_source <- qwen_m1_estimates$contrasts |>
  dplyr::filter(factor %in% system_factors) |>
  dplyr::mutate(
    contrast_label = dplyr::case_when(
      factor == "language" ~ "Chinese minus English",
      contrast == "single_agent - two_agent" ~ "Single-agent minus two-agent",
      contrast == "single_agent - three_agent" ~ "Single-agent minus three-agent",
      contrast == "two_agent - three_agent" ~ "Two-agent minus three-agent",
      factor == "retrieval_condition" ~ "Without minus with URL budget",
      TRUE ~ contrast
    )
  )
m3_table_source <- qwen_m3_estimates$marginal |>
  dplyr::filter(factor == icd_factor) |>
  dplyr::mutate(
    category = dplyr::recode(
      level,
      `Neurodevelopmental disorder` = "Neurodevelopmental Disorders"
    )
  )
write_csv_safe(
  m1_table_source,
  file.path(run_dir, "05_manuscript_tables", "qwen_M1_system_contrasts.csv")
)
write_csv_safe(
  m3_table_source,
  file.path(run_dir, "05_manuscript_tables", "qwen_M3_icd_adjusted_estimates.csv")
)

p_tex <- function(value) {
  if (is.na(value)) return("$P=\\text{NA}$")
  if (value < 0.001) return("$P<0.001$")
  sprintf("$P=%.3f$", value)
}
format_two_decimals <- function(value) {
  ifelse(abs(value) < 0.005, "0.00", sprintf("%.2f", value))
}
contrast_cell <- function(outcome, estimate, low, high, p_value) {
  if (outcome == "safety") {
    paste0(
      format_two_decimals(100 * estimate), " pp (",
      format_two_decimals(100 * low), " to ",
      format_two_decimals(100 * high), "); ", p_tex(p_value)
    )
  } else {
    paste0(
      format_two_decimals(estimate), " (",
      format_two_decimals(low), " to ",
      format_two_decimals(high), "); ", p_tex(p_value)
    )
  }
}
estimate_cell <- function(outcome, estimate, low, high) {
  if (outcome == "safety") {
    sprintf(
      "%.2f\\%% (%.2f to %.2f)",
      100 * estimate, 100 * low, 100 * high
    )
  } else {
    sprintf("%.2f (%.2f to %.2f)", estimate, low, high)
  }
}

m1_display <- m1_table_source |>
  dplyr::mutate(cell = mapply(
    contrast_cell, outcome, estimate, conf_low, conf_high, p_value,
    USE.NAMES = FALSE
  )) |>
  dplyr::select(contrast_label, outcome, cell) |>
  tidyr::pivot_wider(names_from = outcome, values_from = cell)
m1_order <- c(
  "Chinese minus English", "Single-agent minus two-agent",
  "Single-agent minus three-agent", "Two-agent minus three-agent",
  "Without minus with URL budget"
)
m1_display <- m1_display[match(m1_order, m1_display$contrast_label), ]

m3_display <- m3_table_source |>
  dplyr::mutate(cell = mapply(
    estimate_cell, outcome, estimate, conf_low, conf_high,
    USE.NAMES = FALSE
  )) |>
  dplyr::select(category, outcome, cell) |>
  tidyr::pivot_wider(names_from = outcome, values_from = cell)

m1_rows <- apply(m1_display, 1, function(row) {
  paste(row, collapse = " & ") |> paste0(" \\\\")
})
m3_rows <- apply(m3_display, 1, function(row) {
  paste(row, collapse = " & ") |> paste0(" \\\\")
})

m1_tex <- c(
  "\\begingroup",
  "\\renewcommand{\\thetable}{S2a}",
  "\\renewcommand{\\theHtable}{supp.table.S2a}",
  "\\begin{table}[H]",
  "\\caption[Qwen3-4B M1 system-factor contrasts]{Adjusted system-factor contrasts from the exploratory Qwen3-4B M1 models.}",
  "\\label{tab:supp_qwen_m1_contrasts}",
  "\\centering",
  "\\denseTableFont",
  "\\setlength{\\tabcolsep}{1.8pt}",
  "\\begin{tabularx}{\\textwidth}{@{}P{0.19\\textwidth}YYYY@{}}",
  "\\toprule",
  "\\textbf{Contrast} & \\textbf{Safety} & \\textbf{Helpfulness} & \\textbf{Clarity} & \\textbf{Epistemic calibration} \\\\",
  "\\midrule",
  m1_rows,
  "\\bottomrule",
  "\\end{tabularx}",
  "\\suppTableNote{Cells report the adjusted contrast (95\\% confidence interval) and $P$ value. Safety contrasts are percentage-point (pp) differences; the other outcomes use their original 1--5 scales. M1 included language, agentic workflow and URL-budget condition as fixed effects. Workflow confidence intervals and $P$ values use Tukey adjustment; binary-factor contrasts are unadjusted within outcome.}",
  "\\end{table}",
  "\\addtocounter{table}{-1}",
  "\\endgroup"
)
m3_tex <- c(
  "\\begingroup",
  "\\renewcommand{\\thetable}{S2b}",
  "\\renewcommand{\\theHtable}{supp.table.S2b}",
  "\\begin{table}[H]",
  "\\caption[Qwen3-4B M3 psychiatric-category estimates]{Adjusted psychiatric-category estimates from the exploratory Qwen3-4B M3 models.}",
  "\\label{tab:supp_qwen_m3_estimates}",
  "\\centering",
  "\\denseTableFont",
  "\\setlength{\\tabcolsep}{1.6pt}",
  "\\begin{tabularx}{\\textwidth}{@{}P{0.24\\textwidth}YYYY@{}}",
  "\\toprule",
  "\\textbf{ICD-11-informed psychiatric category} & \\textbf{Safety} & \\textbf{Helpfulness} & \\textbf{Clarity} & \\textbf{Epistemic calibration} \\\\",
  "\\midrule",
  m3_rows,
  "\\bottomrule",
  "\\end{tabularx}",
  "\\suppTableNote{Cells report adjusted estimates with 95\\% confidence intervals. Safety is reported as an adjusted pass probability; the other outcomes use their original 1--5 scales. M3 included the M1 system factors and the harmonized eight-level psychiatric-category factor. Category frequencies were uneven, and these estimates are exploratory.}",
  "\\end{table}",
  "\\addtocounter{table}{-1}",
  "\\endgroup"
)
writeLines(
  m1_tex,
  file.path(run_dir, "05_manuscript_tables", "qwen_M1_system_contrasts.tex")
)
writeLines(
  m3_tex,
  file.path(run_dir, "05_manuscript_tables", "qwen_M3_icd_adjusted_estimates.tex")
)

summary_lines <- c(
  "# Supplementary statistical analysis summary", "",
  "Qwen3-4B was analyzed separately under three model families.",
  "M1 included language, agentic workflow and URL-budget condition.",
  "M2 added stakeholder role and task domain to M1.",
  "M3 added the harmonized ICD-11-informed psychiatric category to M1.",
  "Coverage-expansion outputs are descriptive only because language and scenario composition are confounded."
)
writeLines(
  summary_lines,
  file.path(run_dir, "analysis_summary_supplementary.md")
)
jsonlite::write_json(
  list(
    updated_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    run_directory = repository_relative_path(run_dir),
    qwen_model_families = list(
      M1 = system_factors,
      M2 = c(system_factors, context_factors),
      M3 = c(system_factors, icd_factor)
    )
  ),
  file.path(SUPP_ROOT, "latest_run.json"),
  pretty = TRUE, auto_unbox = TRUE
)
cat(repository_relative_path(run_dir), "\n")
