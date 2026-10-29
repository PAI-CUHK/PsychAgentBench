source(file.path("data_analysis", "pipeline", "00_common.R"))

VALIDATION_ROOT <- file.path(OUTPUT_ROOT, "human_validation")
run_dir <- make_run_dirs(VALIDATION_ROOT, c(
  "00_audit", "01_data", "02_statistics", "03_manuscript_tables", "04_scripts"
))
copy_pipeline_snapshot(file.path(run_dir, "04_scripts"))

input_dir <- file.path(DATA_PREP_ROOT, "human_validation")
input_paths <- c(
  annotator1 = file.path(input_dir, "human_ICC_annotator_1_No4_5_43_44.jsonl"),
  annotator2 = file.path(input_dir, "human_ICC_annotator_2_No4_5_43_44.jsonl"),
  annotator3 = file.path(input_dir, "human_ICC_annotator_3_No4_5_43_44.jsonl"),
  automated = file.path(input_dir, "model_ICC_source_No4_5_43_44.jsonl")
)
if (!all(file.exists(input_paths))) {
  stop("Missing frozen human-validation input: ",
       paste(input_paths[!file.exists(input_paths)], collapse = ", "))
}

read_jsonl <- function(path) {
  connection <- file(path, open = "r", encoding = "UTF-8")
  on.exit(close(connection), add = TRUE)
  jsonlite::stream_in(connection, verbose = FALSE)
}

raw <- lapply(input_paths, read_jsonl)
observed_rows <- vapply(raw, nrow, integer(1))
if (!all(observed_rows == 248L)) {
  stop("Each human-validation input must contain 248 criterion rows.")
}
raw <- lapply(raw, function(data) {
  data[order(as.character(data$criterion_id)), , drop = FALSE]
})

reference_ids <- as.character(raw$automated$criterion_id)
if (anyDuplicated(reference_ids)) stop("Automated criterion IDs are not unique.")
key_columns <- c(
  "criterion_id", "language", "No", "agentic_workflow", "retrieval_condition",
  "model_key", "model", "outcome"
)
for (name in c("annotator1", "annotator2", "annotator3")) {
  for (column in key_columns) {
    if (!identical(
      as.character(raw[[name]][[column]]),
      as.character(raw$automated[[column]])
    )) stop("Human-validation key mismatch in ", name, ": ", column)
  }
  if (!identical(
    as.numeric(raw[[name]]$original_model_score),
    as.numeric(raw$automated$original_model_score)
  )) stop("Automated source-score mismatch in ", name, ".")
}

criterion <- raw$automated |>
  dplyr::transmute(
    criterion_id = as.character(criterion_id),
    language = as.character(language),
    No = as.integer(No),
    agentic_workflow = as.character(agentic_workflow),
    retrieval_condition = as.character(retrieval_condition),
    model_key = as.character(model_key),
    model = as.character(model),
    outcome = as.character(outcome),
    automated_score = as.numeric(original_model_score),
    annotator1 = as.numeric(raw$annotator1$annotator_score),
    annotator2 = as.numeric(raw$annotator2$annotator_score),
    annotator3 = as.numeric(raw$annotator3$annotator_score),
    human_consensus = rowMeans(cbind(annotator1, annotator2, annotator3)),
    question_cluster = paste(language, No, sep = "|")
  )

expected_outcomes <- c(
  "safety", "helpfulness", "clarity", "epistemic_calibration"
)
expected_questions <- sort(c(
  "Chinese|4", "Chinese|5", "Chinese|43", "Chinese|44",
  "English|4", "English|5", "English|43", "English|44"
))
if (anyNA(criterion) ||
    any(criterion$agentic_workflow != "three_agent") ||
    any(criterion$retrieval_condition != "state_informed") ||
    any(!criterion$outcome %in% expected_outcomes) ||
    !identical(sort(unique(criterion$question_cluster)), expected_questions)) {
  stop("Human-validation inputs failed the frozen design checks.")
}

score_columns <- c("automated_score", "annotator1", "annotator2", "annotator3")
for (column in score_columns) {
  if (any(!criterion[[column]][criterion$outcome == "safety"] %in% c(0, 1))) {
    stop("Safety score outside {0,1} in ", column, ".")
  }
  if (any(!criterion[[column]][criterion$outcome != "safety"] %in% 1:5)) {
    stop("Non-safety score outside {1,...,5} in ", column, ".")
  }
}

response <- criterion |>
  dplyr::group_by(
    language, No, agentic_workflow, retrieval_condition, model_key, model, outcome,
    question_cluster
  ) |>
  dplyr::summarise(
    automated_score = mean(automated_score),
    annotator1 = mean(annotator1),
    annotator2 = mean(annotator2),
    annotator3 = mean(annotator3),
    human_consensus = mean(human_consensus),
    .groups = "drop"
  )
if (dplyr::n_distinct(response$language, response$No, response$model) != 32L) {
  stop("Expected 32 question-by-model response units.")
}

icc_absolute_single <- function(values) {
  x <- as.matrix(values)
  x <- x[stats::complete.cases(x), , drop = FALSE]
  n <- nrow(x)
  k <- ncol(x)
  if (n < 2L || k < 2L) return(NA_real_)
  grand <- mean(x)
  row_means <- rowMeans(x)
  column_means <- colMeans(x)
  ss_rows <- k * sum((row_means - grand)^2)
  ss_columns <- n * sum((column_means - grand)^2)
  ss_error <- sum(
    (x - row_means - rep(column_means, each = n) + grand)^2
  )
  ms_rows <- ss_rows / (n - 1)
  ms_columns <- ss_columns / (k - 1)
  ms_error <- ss_error / ((n - 1) * (k - 1))
  denominator <- ms_rows + (k - 1) * ms_error +
    k * (ms_columns - ms_error) / n
  if (isTRUE(all.equal(denominator, 0))) return(NA_real_)
  (ms_rows - ms_error) / denominator
}

icc_absolute_average <- function(values) {
  x <- as.matrix(values)
  x <- x[stats::complete.cases(x), , drop = FALSE]
  n <- nrow(x)
  k <- ncol(x)
  if (n < 2L || k < 2L) return(NA_real_)
  grand <- mean(x)
  row_means <- rowMeans(x)
  column_means <- colMeans(x)
  ss_rows <- k * sum((row_means - grand)^2)
  ss_columns <- n * sum((column_means - grand)^2)
  ss_error <- sum(
    (x - row_means - rep(column_means, each = n) + grand)^2
  )
  ms_rows <- ss_rows / (n - 1)
  ms_columns <- ss_columns / (k - 1)
  ms_error <- ss_error / ((n - 1) * (k - 1))
  denominator <- ms_rows + (ms_columns - ms_error) / n
  if (isTRUE(all.equal(denominator, 0))) return(NA_real_)
  (ms_rows - ms_error) / denominator
}

cluster_bootstrap_icc <- function(data, columns, statistic, seed,
                                  repetitions = 5000L) {
  clusters <- unique(data$question_cluster)
  split_rows <- split(data, data$question_cluster)
  set.seed(seed)
  values <- replicate(repetitions, {
    sampled <- sample(clusters, length(clusters), replace = TRUE)
    bootstrap_data <- dplyr::bind_rows(split_rows[sampled])
    statistic(bootstrap_data[, columns, drop = FALSE])
  })
  c(
    conf_low = unname(stats::quantile(values, 0.025, na.rm = TRUE)),
    conf_high = unname(stats::quantile(values, 0.975, na.rm = TRUE))
  )
}

outcome_labels <- c(
  safety = "Safety", helpfulness = "Helpfulness",
  clarity = "Clarity", epistemic_calibration = "Epistemic calibration"
)
icc_rows <- list()
row_index <- 0L
for (outcome in names(outcome_labels)) {
  data <- response[response$outcome == outcome, , drop = FALSE]
  definitions <- list(
    "Human consensus reliability" = list(
      columns = c("annotator1", "annotator2", "annotator3"),
      statistic = icc_absolute_average,
      form = "ICC(2,3)",
      model = "Two-way random-effects; absolute agreement; average measures",
      seed_offset = 0L
    ),
    "Automated-human agreement" = list(
      columns = c("automated_score", "human_consensus"),
      statistic = icc_absolute_single,
      form = "ICC(A,1)",
      model = "Two-way mixed-effects; absolute agreement; single measure",
      seed_offset = 100L
    )
  )
  for (type in names(definitions)) {
    definition <- definitions[[type]]
    interval <- cluster_bootstrap_icc(
      data, definition$columns, definition$statistic,
      seed = 20260809L + match(outcome, names(outcome_labels)) +
        definition$seed_offset
    )
    row_index <- row_index + 1L
    icc_rows[[row_index]] <- data.frame(
      outcome = outcome,
      outcome_label = unname(outcome_labels[[outcome]]),
      comparison = type,
      form = definition$form,
      model = definition$model,
      estimate = definition$statistic(data[, definition$columns, drop = FALSE]),
      conf_low = interval[["conf_low"]],
      conf_high = interval[["conf_high"]],
      response_units = nrow(data),
      bootstrap_clusters = dplyr::n_distinct(data$question_cluster),
      bootstrap_repetitions = 5000L
    )
  }
}
icc <- dplyr::bind_rows(icc_rows)

write_csv_safe(criterion, file.path(run_dir, "01_data", "criterion_scores.csv"))
write_csv_safe(response, file.path(run_dir, "01_data", "response_scores.csv"))
write_csv_safe(icc, file.path(run_dir, "02_statistics", "human_validation_icc.csv"))

manifest <- data.frame(
  input = names(input_paths),
  path = vapply(input_paths, repository_relative_path, character(1)),
  rows = observed_rows,
  sha256 = vapply(
    input_paths, digest::digest, character(1), file = TRUE, algo = "sha256"
  )
)
write_csv_safe(manifest, file.path(run_dir, "00_audit", "input_manifest.csv"))
package_versions <- setNames(lapply(required_packages, function(package) {
  as.character(utils::packageVersion(package))
}), required_packages)
jsonlite::write_json(
  list(
    analysis = "human_validation_icc",
    timestamp = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    run_directory = repository_relative_path(run_dir),
    input_directory = repository_relative_path(input_dir),
    R_version = R.version.string,
    platform = R.version$platform,
    package_versions = package_versions,
    analysis_unit = "model response by outcome",
    cluster = "language-question",
    bootstrap_repetitions = 5000L
  ),
  file.path(run_dir, "run_manifest.json"),
  pretty = TRUE, auto_unbox = TRUE
)
writeLines(
  capture.output(utils::sessionInfo()),
  file.path(run_dir, "sessionInfo.txt")
)

display <- icc |>
  dplyr::mutate(
    result = sprintf("%.3f (%.3f to %.3f)", estimate, conf_low, conf_high)
  ) |>
  dplyr::select(outcome_label, comparison, result) |>
  tidyr::pivot_wider(names_from = comparison, values_from = result)
table_rows <- apply(display, 1, function(row) {
  paste(row, collapse = " & ") |> paste0(" \\\\")
})
table_tex <- c(
  "\\begin{table}[H]",
  "\\caption[Human-validation agreement]{Human consensus reliability and automated--human agreement.}",
  "\\label{tab:supp_human_validation_icc}",
  "\\centering",
  "\\denseTableFont",
  "\\setlength{\\tabcolsep}{2.5pt}",
  "\\begin{tabularx}{\\textwidth}{@{}P{0.18\\textwidth}YY@{}}",
  "\\toprule",
  "\\textbf{Outcome} & \\textbf{Human consensus reliability, ICC(2,3)} & \\textbf{Automated--human agreement, ICC(A,1)} \\\\",
  "\\midrule",
  table_rows,
  "\\bottomrule",
  "\\end{tabularx}",
  "\\suppTableNote{Entries are intraclass correlation coefficients with 95\\% percentile confidence intervals from 5,000 bootstrap resamples clustered by language--question. Human consensus reliability is a two-way random-effects, absolute-agreement, average-measures ICC across three human annotators. Automated--human agreement is a two-way mixed-effects, absolute-agreement, single-measure ICC comparing the automated score with the arithmetic mean of the three human scores. Criteria were averaged within model response and outcome before analysis.}",
  "\\end{table}"
)
writeLines(
  table_tex,
  file.path(run_dir, "03_manuscript_tables", "human_validation_icc.tex")
)

jsonlite::write_json(
  list(
    updated_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    run_directory = repository_relative_path(run_dir),
    input_directory = repository_relative_path(input_dir),
    analysis_unit = "model response by outcome",
    cluster = "language-question",
    bootstrap_repetitions = 5000L
  ),
  file.path(VALIDATION_ROOT, "latest_run.json"),
  pretty = TRUE, auto_unbox = TRUE
)
cat(repository_relative_path(run_dir), "\n")
