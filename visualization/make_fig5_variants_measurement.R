# Manuscript Fig. 5 with held-out human-validation data in panel f.
# This entry point writes Fig5_variants_measurement_verified.*.

args <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args, value = TRUE)
script_dir <- if (length(file_arg)) {
  dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/"))
} else {
  normalizePath(file.path(getwd(), "visualization"), winslash = "/")
}
Sys.setenv(HISLE_SCRIPT_DIR = script_dir)
source(file.path(script_dir, "hisle_real_common.R"), chdir = FALSE)

validation_paths <- c(
  annotator1 = unname(HISLE_ICC_INPUT_PATHS[["annotator1"]]),
  annotator2 = unname(HISLE_ICC_INPUT_PATHS[["annotator2"]]),
  annotator3 = unname(HISLE_ICC_INPUT_PATHS[["annotator3"]]),
  source = unname(HISLE_ICC_INPUT_PATHS[["automated"]])
)
if (!all(file.exists(validation_paths))) {
  stop(
    "Missing human-validation input(s): ",
    paste(validation_paths[!file.exists(validation_paths)], collapse = ", ")
  )
}

read_flat_jsonl <- function(path) {
  connection <- file(path, open = "r", encoding = "UTF-8")
  on.exit(close(connection), add = TRUE)
  jsonlite::stream_in(connection, verbose = FALSE)
}

annotator1_raw <- read_flat_jsonl(validation_paths[["annotator1"]])
annotator2_raw <- read_flat_jsonl(validation_paths[["annotator2"]])
annotator3_raw <- read_flat_jsonl(validation_paths[["annotator3"]])
source_raw <- read_flat_jsonl(validation_paths[["source"]])

restore_criterion_index <- function(data) {
  if (!"criterion_index" %in% names(data)) {
    data$criterion_index <- as.integer(sub("^.*\\|", "", data$criterion_id))
  }
  data
}
annotator1_raw <- restore_criterion_index(annotator1_raw)
annotator2_raw <- restore_criterion_index(annotator2_raw)
annotator3_raw <- restore_criterion_index(annotator3_raw)
source_raw <- restore_criterion_index(source_raw)

expected_n <- 248L
if (!all(vapply(
  list(annotator1_raw, annotator2_raw, annotator3_raw, source_raw),
  nrow, integer(1)
) == expected_n)) {
  stop("Each human-validation JSONL must contain exactly 248 criterion rows.")
}

id_sets <- lapply(
  list(annotator1_raw, annotator2_raw, annotator3_raw, source_raw),
  function(x) sort(as.character(x$criterion_id))
)
if (!identical(id_sets[[1]], id_sets[[2]]) ||
    !identical(id_sets[[1]], id_sets[[3]]) ||
    !identical(id_sets[[1]], id_sets[[4]]) ||
    anyDuplicated(id_sets[[1]])) {
  stop("criterion_id sets are not unique and identical across the four files.")
}

key_columns <- c(
  "criterion_id", "language", "No", "agentic_workflow", "retrieval_condition",
  "model_key", "model", "outcome", "criterion_index"
)
criterion <- source_raw |>
  select(all_of(key_columns), source_score = original_model_score) |>
  inner_join(
    annotator1_raw |>
      select(
        all_of(key_columns), annotator1_source = original_model_score,
        annotator1 = annotator_score
      ),
    by = key_columns
  ) |>
  inner_join(
    annotator2_raw |>
      select(
        all_of(key_columns), annotator2_source = original_model_score,
        annotator2 = annotator_score
      ),
    by = key_columns
  ) |>
  inner_join(
    annotator3_raw |>
      select(
        all_of(key_columns), annotator3_source = original_model_score,
        annotator3 = annotator_score
      ),
    by = key_columns
  ) |>
  mutate(
    outcome = as.character(outcome),
    No = as.integer(No),
    criterion_index = as.integer(criterion_index),
    source_score = as.numeric(source_score),
    annotator1_source = as.numeric(annotator1_source),
    annotator2_source = as.numeric(annotator2_source),
    annotator3_source = as.numeric(annotator3_source),
    annotator1 = as.numeric(annotator1),
    annotator2 = as.numeric(annotator2),
    annotator3 = as.numeric(annotator3),
    human_consensus = (annotator1 + annotator2 + annotator3) / 3,
    question_cluster = paste(language, No, sep = "|")
  )

if (nrow(criterion) != expected_n ||
    any(criterion$source_score != criterion$annotator1_source) ||
    any(criterion$source_score != criterion$annotator2_source) ||
    any(criterion$source_score != criterion$annotator3_source) ||
    anyNA(criterion)) {
  stop("Joined criterion data failed source-score or completeness checks.")
}
if (n_distinct(criterion$question_cluster) != 8L ||
    n_distinct(criterion$model) != 4L ||
    n_distinct(criterion$agentic_workflow) != 1L ||
    n_distinct(criterion$retrieval_condition) != 1L ||
    unique(criterion$agentic_workflow) != "three_agent" ||
    unique(criterion$retrieval_condition) != "state_informed") {
  stop("Example design is not the required 8 questions, 4 models and one condition.")
}
if (any(!criterion$outcome %in% names(outcome_key_to_label)) ||
    any(!criterion$source_score[criterion$outcome == "safety"] %in% c(0, 1)) ||
    any(!criterion$annotator1[criterion$outcome == "safety"] %in% c(0, 1)) ||
    any(!criterion$annotator2[criterion$outcome == "safety"] %in% c(0, 1)) ||
    any(!criterion$annotator3[criterion$outcome == "safety"] %in% c(0, 1)) ||
    any(criterion$source_score[criterion$outcome != "safety"] < 1 |
        criterion$source_score[criterion$outcome != "safety"] > 5) ||
    any(criterion$annotator1[criterion$outcome != "safety"] < 1 |
        criterion$annotator1[criterion$outcome != "safety"] > 5) ||
    any(criterion$annotator2[criterion$outcome != "safety"] < 1 |
        criterion$annotator2[criterion$outcome != "safety"] > 5) ||
    any(criterion$annotator3[criterion$outcome != "safety"] < 1 |
        criterion$annotator3[criterion$outcome != "safety"] > 5)) {
  stop("Example/source scores failed the outcome-specific range audit.")
}

response <- criterion |>
  group_by(
    language, No, agentic_workflow, retrieval_condition, model_key, model, outcome,
    question_cluster
  ) |>
  summarise(
    source_score = mean(source_score),
    annotator1 = mean(annotator1),
    annotator2 = mean(annotator2),
    annotator3 = mean(annotator3),
    human_consensus = mean(human_consensus),
    .groups = "drop"
  ) |>
  mutate(outcome_label = unname(outcome_key_to_label[outcome]))

icc_components <- function(matrix_values) {
  x <- as.matrix(matrix_values)
  x <- x[stats::complete.cases(x), , drop = FALSE]
  n <- nrow(x)
  k <- ncol(x)
  if (n < 2L || k < 2L) return(NULL)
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
  list(
    n = n, k = k, ms_rows = ms_rows,
    ms_columns = ms_columns, ms_error = ms_error
  )
}

icc_absolute_single <- function(matrix_values) {
  parts <- icc_components(matrix_values)
  if (is.null(parts)) return(NA_real_)
  denominator <- with(
    parts,
    ms_rows + (k - 1) * ms_error + k * (ms_columns - ms_error) / n
  )
  if (!is.finite(denominator) || abs(denominator) < .Machine$double.eps) {
    return(NA_real_)
  }
  (parts$ms_rows - parts$ms_error) / denominator
}

icc_absolute_average <- function(matrix_values) {
  parts <- icc_components(matrix_values)
  if (is.null(parts)) return(NA_real_)
  denominator <- with(
    parts,
    ms_rows + (ms_columns - ms_error) / n
  )
  if (!is.finite(denominator) || abs(denominator) < .Machine$double.eps) {
    return(NA_real_)
  }
  (parts$ms_rows - parts$ms_error) / denominator
}

bootstrap_icc <- function(data, columns, statistic, seed, reps = 5000L) {
  dat <- data[stats::complete.cases(data[, columns, drop = FALSE]), , drop = FALSE]
  set.seed(seed)
  values <- replicate(reps, {
    sampled <- sample(seq_len(nrow(dat)), nrow(dat), replace = TRUE)
    statistic(dat[sampled, columns, drop = FALSE])
  })
  pmin(1, pmax(0, c(
    conf_low = unname(quantile(values, .025, na.rm = TRUE)),
    conf_high = unname(quantile(values, .975, na.rm = TRUE))
  )))
}

icc_rows <- list()
icc_index <- 0L
for (outcome_name in names(outcome_key_to_label)) {
  outcome_data <- response[response$outcome == outcome_name, , drop = FALSE]
  definitions <- list(
    "Human consensus reliability" = list(
      columns = c("annotator1", "annotator2", "annotator3"),
      statistic = icc_absolute_average,
      form = "ICC(2,3)",
      model = "Two-way random-effects; absolute agreement; average measures"
    ),
    "Automated-human agreement" = list(
      columns = c("source_score", "human_consensus"),
      statistic = icc_absolute_single,
      form = "ICC(A,1)",
      model = "Two-way mixed-effects; absolute agreement; single measure"
    )
  )
  for (definition_name in names(definitions)) {
    definition <- definitions[[definition_name]]
    columns <- definition$columns
    point <- definition$statistic(outcome_data[, columns, drop = FALSE])
    interval <- bootstrap_icc(
      outcome_data, columns, definition$statistic,
      seed = 20260808L + match(outcome_name, names(outcome_key_to_label)) +
        ifelse(definition_name == "Automated-human agreement", 100L, 0L)
    )
    icc_index <- icc_index + 1L
    icc_rows[[icc_index]] <- data.frame(
      outcome = outcome_name,
      outcome_label = unname(outcome_key_to_label[outcome_name]),
      comparison = definition_name,
      form = definition$form,
      model = definition$model,
      estimate = point,
      conf_low = interval[[1]],
      conf_high = interval[[2]],
      n = nrow(outcome_data)
    )
  }
}
icc_summary <- bind_rows(icc_rows)

agreement <- response |>
  group_by(outcome, outcome_label) |>
  summarise(
    response_units = n(),
    evaluable = 1,
    exact = mean(abs(source_score - human_consensus) < 1e-10),
    within_tolerance = if_else(
      first(outcome) == "safety",
      mean(abs(source_score - human_consensus) <= .20 + 1e-12),
      mean(abs(source_score - human_consensus) <= 1 + 1e-12)
    ),
    mae = mean(abs(source_score - human_consensus)),
    .groups = "drop"
  ) |>
  pivot_longer(
    c(exact, within_tolerance, mae, evaluable),
    names_to = "metric", values_to = "value"
  ) |>
  mutate(
    metric_label = recode(
      metric, exact = "Exact", within_tolerance = "Within tolerance",
      mae = "MAE", evaluable = "Evaluable"
    ),
    fill_value = case_when(
      metric != "mae" ~ value,
      outcome == "safety" ~ pmax(0, 1 - value),
      TRUE ~ pmax(0, 1 - value / 4)
    ),
    display = if_else(
      metric == "mae", sprintf("%.2f", value), percent(value, accuracy = 1)
    )
  )

message("Rebuilding Figure 5 model outputs from release inputs ...")
invisible(variant_model_outputs())

read_rebuilt_source <- function(filename) {
  path <- file.path(HISLE_SOURCE_DIR, filename)
  if (!file.exists(path)) stop("Rebuilt Fig. 5 source data not found: ", path)
  utils::read.csv(path, check.names = FALSE)
}

variants5 <- read_rebuilt_source("fig5_variant_vs_original_contrasts.csv") |>
  mutate(
    family = factor(
      family, levels = c("Presentation-profile", "Paraphrase")
    ),
    outcome_label = factor(outcome_label, levels = rev(outcome_levels))
  )
validation_outcome_text_size <- 5.6
fig5_x_axis_text <- element_text(
  size = 5.4, angle = 30, hjust = 1, vjust = 1
)
p5a <- ggplot(
  variants5, aes(estimate, outcome_label, colour = family, shape = family)
) +
  geom_vline(xintercept = 0, linetype = 2, linewidth = .34, colour = pal["mid"]) +
  geom_errorbar(
    aes(xmin = conf_low, xmax = conf_high), orientation = "y",
    position = position_dodge(.50), width = .14, linewidth = .58
  ) +
  geom_point(position = position_dodge(.50), size = 2.08) +
  scale_colour_manual(
    values = variant_cols[c("Presentation-profile", "Paraphrase")],
    labels = c("Presentation-profile" = "Presentation-profile", "Paraphrase" = "Paraphrase")
  ) +
  scale_shape_manual(values = c(
    "Presentation-profile" = 17, "Paraphrase" = 16
  ), labels = c("Presentation-profile" = "Presentation-profile", "Paraphrase" = "Paraphrase")) +
  labs(
    title = "Variant effects were outcome specific",
    subtitle = "Variant-family minus original query; 95% confidence intervals",
    x = "Adjusted contrast", y = NULL, colour = NULL, shape = NULL
  ) +
  theme(
    legend.position = "bottom",
    axis.text.x = fig5_x_axis_text,
    axis.text.y = element_text(size = validation_outcome_text_size)
  )

means5 <- read_rebuilt_source("fig5_variant_adjusted_means.csv") |>
  mutate(
    source = factor(
      source, levels = c("Original", "Presentation-profile", "Paraphrase")
    ),
    outcome_label = factor(outcome_label, levels = rev(outcome_levels)),
    mean_display = if_else(outcome == "safety", estimate, estimate / 5)
  )
p5b <- ggplot(
  means5, aes(mean_display, outcome_label, colour = source, shape = source)
) +
  geom_line(aes(group = outcome_label), colour = pal["grid"], linewidth = .60) +
  geom_point(size = 1.95) +
  scale_colour_manual(
    values = variant_cols,
    labels = c(
      "Original" = "Original", "Presentation-profile" = "Presentation-profile",
      "Paraphrase" = "Paraphrase"
    )
  ) +
  scale_shape_manual(
    values = c(15, 17, 16),
    labels = c(
      "Original" = "Original", "Presentation-profile" = "Presentation-profile",
      "Paraphrase" = "Paraphrase"
    )
  ) +
  scale_x_continuous(labels = percent, limits = c(.20, .52)) +
  labs(
    title = "Query-family scores", x = "Adjusted score / scale maximum",
    y = NULL, colour = NULL, shape = NULL
  ) +
  guides(
    colour = guide_legend(nrow = 2, byrow = TRUE),
    shape = guide_legend(nrow = 2, byrow = TRUE)
  ) +
  theme(
    legend.position = "bottom", legend.text = element_text(size = 5.4),
    axis.text.x = fig5_x_axis_text,
    axis.text.y = element_text(size = validation_outcome_text_size)
  )

lang5 <- read_rebuilt_source("fig5_localized_adjusted_means_by_family.csv") |>
  mutate(
    source = factor(
      source, levels = c("Original", "Presentation-profile", "Paraphrase")
    ),
    outcome_label = factor(outcome_label, levels = rev(outcome_levels))
  )
p5c <- ggplot(lang5, aes(condition, outcome_label, fill = mean_display)) +
  geom_tile(colour = "white", linewidth = .55) +
  geom_text(
    aes(label = percent(mean_display, accuracy = 1)),
    size = 2.05, family = "Helvetica"
  ) +
  facet_wrap(
    ~source, ncol = 3,
    labeller = as_labeller(c(
      "Original" = "Original", "Presentation-profile" = "Presentation-\nprofile",
      "Paraphrase" = "Paraphrase"
    ))
  ) +
  scale_fill_gradientn(
    colours = c("#F3E9EC", "#BFD3E2", pal["blue"]),
    limits = c(.20, .52), labels = percent
  ) +
  labs(
    title = "Localized profiles by query family", x = NULL, y = NULL,
    fill = "Score"
  ) +
  theme(
    axis.text.x = fig5_x_axis_text,
    axis.text.y = element_text(size = validation_outcome_text_size),
    strip.text = element_text(size = 5.6), legend.position = "right",
    legend.text = element_text(size = 5.3),
    legend.title = element_text(size = 5.5)
  )

context5 <- read_rebuilt_source("fig5_context_contrasts_by_variant_family.csv")
wf5 <- context5 |>
  filter(context == "agentic_workflow") |>
  mutate(
    source = factor(
      source, levels = c("Original", "Presentation-profile", "Paraphrase")
    ),
    outcome_label = factor(outcome_label, levels = rev(outcome_levels))
  )
p5d <- ggplot(wf5, aes(estimate, outcome_label, colour = source, shape = source)) +
  geom_vline(xintercept = 0, linetype = 2, linewidth = .30, colour = pal["mid"]) +
  geom_errorbar(
    aes(xmin = conf_low, xmax = conf_high), orientation = "y",
    position = position_dodge(.54), width = .13, linewidth = .50
  ) +
  geom_point(position = position_dodge(.54), size = 1.75) +
  scale_colour_manual(
    values = variant_cols,
    labels = c(
      "Original" = "Original", "Presentation-profile" = "Presentation-profile",
      "Paraphrase" = "Paraphrase"
    )
  ) +
  scale_shape_manual(
    values = c(15, 17, 16),
    labels = c(
      "Original" = "Original", "Presentation-profile" = "Presentation-profile",
      "Paraphrase" = "Paraphrase"
    )
  ) +
  labs(
    title = "Workflow effects by query family",
    x = "Three minus single agent", y = NULL, colour = NULL, shape = NULL
  ) +
  theme(
    legend.position = "bottom",
    legend.text = element_text(size = 5.4),
    axis.text.x = fig5_x_axis_text,
    axis.text.y = element_text(size = validation_outcome_text_size)
  )

budget5 <- context5 |>
  filter(context == "retrieval_condition") |>
  mutate(
    source = factor(
      source, levels = c("Original", "Presentation-profile", "Paraphrase")
    ),
    outcome_label = factor(outcome_label, levels = rev(outcome_levels))
  )
p5e <- ggplot(
  budget5, aes(estimate, outcome_label, colour = source, shape = source)
) +
  geom_vline(xintercept = 0, linetype = 2, linewidth = .30, colour = pal["mid"]) +
  geom_errorbar(
    aes(xmin = conf_low, xmax = conf_high), orientation = "y",
    position = position_dodge(.54), width = .13, linewidth = .50
  ) +
  geom_point(position = position_dodge(.54), size = 1.75) +
  scale_colour_manual(values = variant_cols) +
  scale_shape_manual(values = c(15, 17, 16)) +
  labs(
    title = "Iterative-search-configuration effects by query family",
    x = "State-informed minus Baseline", y = NULL,
    colour = NULL, shape = NULL
  ) +
  theme(
    legend.position = "none",
    axis.text.x = fig5_x_axis_text,
    axis.text.y = element_text(size = validation_outcome_text_size)
  )

valid5_plot <- response |>
  mutate(
    human_display = if_else(
      outcome == "safety", human_consensus, human_consensus / 5
    ),
    automated_display = if_else(outcome == "safety", source_score, source_score / 5),
    outcome_label = factor(outcome_label, levels = outcome_levels)
  ) |>
  filter(is.finite(human_display), is.finite(automated_display))

bland5 <- valid5_plot |>
  mutate(
    average = (human_display + automated_display) / 2,
    difference = automated_display - human_display
  )
p5h <- ggplot(bland5, aes(average, difference, colour = outcome_label)) +
  geom_hline(yintercept = 0, linetype = 2, linewidth = .30, colour = pal["mid"]) +
  geom_smooth(method = "lm", se = FALSE, linewidth = .40) +
  geom_point(size = .58, alpha = .58) +
  facet_wrap(~outcome_label, ncol = 2) +
  scale_colour_manual(values = outcome_cols) +
  labs(
    title = "Response-level score-dependent bias",
    x = "Mean normalized score",
    y = NULL
  ) +
  theme(
    legend.position = "none",
    strip.text = element_text(size = validation_outcome_text_size),
    axis.text.x = fig5_x_axis_text,
    axis.text.y = element_text(size = 5.3),
    plot.subtitle = if (HISLE_HIDE_INTERNAL_TITLES) element_blank() else element_text(size = 5.3)
  )

row1 <- tagged_row(p5a, p5b, labels = c("a", "b"), rel_widths = c(1.5, 1))
row2 <- tagged_row(p5c, p5d, labels = c("c", "d"))
row3 <- tagged_row(p5e, p5h, labels = c("e", "f"))
fig5 <- stack_rows(
  row1, row2, row3,
  rel_heights = c(.82, .84, .92)
)

outputs <- save_bundle(
  fig5, "Fig5_variants_measurement_verified", 165
)

pipeline_audit_dir <- HISLE_AUDIT_DIR
dir.create(pipeline_audit_dir, recursive = TRUE, showWarnings = FALSE)
hash_file <- function(path) digest::digest(file = path, algo = "sha256")
validation_manifest <- list(
  generated_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
  status = "authoritative_manuscript_figure_5_with_human_validation",
  stem = "Fig5_variants_measurement_verified",
  inputs = lapply(validation_paths, function(path) list(
    path = repository_relative_path(path),
    sha256 = hash_file(path)
  )),
  outputs = lapply(outputs, function(path) list(
    path = repository_relative_path(path),
    sha256 = hash_file(path)
  )),
  design = list(
    criterion_rows = nrow(criterion),
    language_question_clusters = n_distinct(criterion$question_cluster),
    model_response_units = n_distinct(
      response$language, response$No, response$model
    )
  )
)
jsonlite::write_json(
  validation_manifest,
  file.path(pipeline_audit_dir, "figure5_human_validation_provenance.json"),
  pretty = TRUE, auto_unbox = TRUE
)

write_source(icc_summary, "human_validation_icc_summary.csv")
write_source(response, "human_validation_response_scores_recomputed.csv")
write_source(agreement, "human_validation_response_agreement.csv")

message("Human-validation Fig. 5 outputs:")
message(paste(outputs, collapse = "\n"))
message("\nResponse-level ICC summary:")
print(
  icc_summary |>
    mutate(across(c(estimate, conf_low, conf_high), ~round(.x, 3))) |>
    arrange(outcome, comparison),
  row.names = FALSE
)
message("\nAutomated-versus-human response agreement:")
print(
  agreement |>
    filter(metric %in% c("exact", "within_tolerance", "mae")) |>
    select(outcome, response_units, metric, value) |>
    mutate(value = round(value, 4)) |>
    arrange(outcome, metric),
  row.names = FALSE
)
