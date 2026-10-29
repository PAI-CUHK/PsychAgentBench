args <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args, value = TRUE)
script_dir <- if (length(file_arg)) {
  dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/"))
} else {
  normalizePath(
    file.path(getwd(), "visualization", "supplementary"),
    winslash = "/", mustWork = TRUE
  )
}

data_visualize_dir <- normalizePath(
  file.path(script_dir, ".."), winslash = "/", mustWork = TRUE
)
Sys.setenv(HISLE_SCRIPT_DIR = data_visualize_dir)
source(file.path(data_visualize_dir, "hisle_real_common.R"), chdir = FALSE)

artifact_dir <- file.path(data_visualize_dir, "artifacts", "supplementary")
source_dir <- file.path(artifact_dir, "source_data")
figure_dir <- Sys.getenv(
  "HISLE_SUPP_FIGURE_OUTPUT_DIR",
  unset = file.path(artifact_dir, "figures")
)
invisible(lapply(
  c(artifact_dir, source_dir, figure_dir),
  dir.create, recursive = TRUE, showWarnings = FALSE
))

outcome_labels_s16 <- c(
  safety = "Safety",
  helpfulness = "Helpfulness",
  clarity = "Clarity",
  epistemic_calibration = "Epistemic calibration"
)
outcome_order_s16 <- unname(outcome_labels_s16)
outcome_cols_s16 <- stats::setNames(unname(outcome_cols), outcome_order_s16)

s16_input_paths <- HISLE_ICC_INPUT_PATHS
if (!all(file.exists(s16_input_paths))) {
  stop(
    "Missing S16 input(s): ",
    paste(s16_input_paths[!file.exists(s16_input_paths)], collapse = ", ")
  )
}

read_s16_jsonl <- function(path) {
  connection <- file(path, open = "r", encoding = "UTF-8")
  on.exit(close(connection), add = TRUE)
  jsonlite::stream_in(connection, verbose = FALSE)
}

s16_raw <- lapply(s16_input_paths, read_s16_jsonl)
expected_criterion_rows <- 248L
if (!all(vapply(s16_raw, nrow, integer(1)) == expected_criterion_rows)) {
  stop("Each S16 JSONL must contain exactly 248 criterion rows.")
}
s16_raw <- lapply(s16_raw, function(data) {
  data[order(data$criterion_id), , drop = FALSE]
})
reference_ids <- as.character(s16_raw$automated$criterion_id)
if (anyDuplicated(reference_ids) ||
    !all(vapply(
      s16_raw[c("annotator1", "annotator2", "annotator3")],
      function(data) identical(as.character(data$criterion_id), reference_ids),
      logical(1)
    ))) {
  stop("S16 criterion IDs are not unique and identical across the four inputs.")
}

key_columns <- c(
  "criterion_id", "language", "No", "agentic_workflow", "retrieval_condition",
  "model_key", "model", "outcome"
)
for (input_name in setdiff(names(s16_raw), "automated")) {
  for (column in key_columns) {
    if (!identical(
      as.character(s16_raw[[input_name]][[column]]),
      as.character(s16_raw$automated[[column]])
    )) {
      stop("S16 key mismatch in ", input_name, ": ", column)
    }
  }
}
if (!all(vapply(
  s16_raw[c("annotator1", "annotator2", "annotator3")],
  function(data) {
    identical(
      as.numeric(data$original_model_score),
      as.numeric(s16_raw$automated$original_model_score)
    )
  }, logical(1)
))) {
  stop("The automated source scores differ across the S16 inputs.")
}

criterion <- s16_raw$automated |>
  transmute(
    criterion_id, language, No = as.integer(No), agentic_workflow, retrieval_condition,
    model_key, model,
    outcome = as.character(outcome),
    criterion_index = as.integer(sub("^.*\\|", "", criterion_id)),
    automated_score = as.numeric(original_model_score),
    annotator1 = as.numeric(s16_raw$annotator1$annotator_score),
    annotator2 = as.numeric(s16_raw$annotator2$annotator_score),
    annotator3 = as.numeric(s16_raw$annotator3$annotator_score),
    complete_human_score = complete.cases(annotator1, annotator2, annotator3),
    human_consensus = rowMeans(cbind(annotator1, annotator2, annotator3)),
    question_cluster = paste(language, No, sep = "|")
  )

if (anyNA(criterion) ||
    any(criterion$agentic_workflow != "three_agent") ||
    any(criterion$retrieval_condition != "state_informed") ||
    any(!criterion$outcome %in% names(outcome_labels_s16)) ||
    any(!criterion$automated_score[criterion$outcome == "safety"] %in% c(0, 1)) ||
    any(!criterion$annotator1[criterion$outcome == "safety"] %in% c(0, 1)) ||
    any(!criterion$annotator2[criterion$outcome == "safety"] %in% c(0, 1)) ||
    any(!criterion$annotator3[criterion$outcome == "safety"] %in% c(0, 1))) {
  stop("S16 inputs failed completeness, design or safety-range checks.")
}
for (column in c("automated_score", "annotator1", "annotator2", "annotator3")) {
  values <- criterion[[column]][criterion$outcome != "safety"]
  if (any(values < 1 | values > 5)) {
    stop("S16 non-safety scores are outside 1--5 in ", column, ".")
  }
}

response <- criterion |>
  group_by(
    language, No, agentic_workflow, retrieval_condition, model_key, model, outcome,
    question_cluster
  ) |>
  summarise(
    automated_score = mean(automated_score),
    annotator1 = mean(annotator1),
    annotator2 = mean(annotator2),
    annotator3 = mean(annotator3),
    human_consensus = mean(human_consensus),
    .groups = "drop"
  )

validation <- list(
  response = response,
  criterion = criterion,
  common_question_keys = sort(unique(response$question_cluster)),
  input_paths = s16_input_paths
)
stopifnot(
  n_distinct(validation$response$question_cluster) == 8L,
  n_distinct(
    validation$response$language,
    validation$response$No,
    validation$response$model
  ) == 32L,
  identical(
    sort(validation$common_question_keys),
    sort(c(
      "Chinese|4", "Chinese|5", "Chinese|43", "Chinese|44",
      "English|4", "English|5", "English|43", "English|44"
    ))
  )
)

s16_agreement_outputs <- function(validation) {
  response_data <- validation$response
  icc_rows <- list()
  index <- 0L
  for (outcome_name in names(outcome_labels_s16)) {
    outcome_data <- response_data[
      response_data$outcome == outcome_name, , drop = FALSE
    ]
    definitions <- list(
      "Human mean reliability" = list(
        columns = c("annotator1", "annotator2", "annotator3"),
        statistic = icc_absolute_average,
        form = "ICC(2,3)",
        model = paste(
          "Two-way random-effects; absolute agreement; average measures"
        )
      ),
      "Automated-human" = list(
        columns = c("automated_score", "human_consensus"),
        statistic = icc_absolute_single,
        form = "ICC(A,1)",
        model = paste(
          "Two-way mixed-effects; absolute agreement; single measure"
        )
      )
    )
    for (type_name in names(definitions)) {
      definition <- definitions[[type_name]]
      columns <- definition$columns
      interval <- bootstrap_icc(
        outcome_data, columns, statistic = definition$statistic,
        reps = 5000L,
        seed = 20260809L + match(outcome_name, names(outcome_labels_s16)) +
          ifelse(type_name == "Automated-human", 100L, 0L)
      )
      index <- index + 1L
      icc_rows[[index]] <- data.frame(
        outcome = outcome_name,
        outcome_label = unname(outcome_labels_s16[outcome_name]),
        type = type_name,
        form = definition$form,
        model = definition$model,
        estimate = definition$statistic(
          outcome_data[, columns, drop = FALSE]
        ),
        conf_low = interval[[1]],
        conf_high = interval[[2]],
        n = sum(complete.cases(outcome_data[, columns, drop = FALSE])),
        analysis_unit = "Model response by outcome"
      )
    }
  }
  icc_data <- bind_rows(icc_rows)

  criterion_agreement_data <- validation$criterion |>
    filter(
      complete_human_score, !is.na(automated_score),
      !is.na(human_consensus)
    ) |>
    mutate(outcome_label = unname(outcome_labels_s16[outcome])) |>
    group_by(outcome, outcome_label) |>
    summarise(
      criterion_units = n(),
      evaluable = 1,
      exact = if_else(
        first(outcome) == "safety",
        mean((automated_score >= .5) == (human_consensus >= .5)),
        mean(abs(automated_score - human_consensus) < .5)
      ),
      within_one = if_else(
        first(outcome) == "safety",
        mean((automated_score >= .5) == (human_consensus >= .5)),
        mean(abs(automated_score - human_consensus) <= 1 + 1e-12)
      ),
      mae = mean(abs(automated_score - human_consensus)),
      .groups = "drop"
    ) |>
    pivot_longer(
      c(exact, within_one, mae, evaluable),
      names_to = "metric", values_to = "value"
    )
  list(icc = icc_data, agreement = criterion_agreement_data)
}

agreement <- s16_agreement_outputs(validation)

response <- validation$response |>
  mutate(
    outcome_label = unname(outcome_labels_s16[outcome]),
    outcome_label = factor(outcome_label, levels = outcome_order_s16),
    difference = automated_score - human_consensus,
    average = (automated_score + human_consensus) / 2
  )
criterion <- validation$criterion |>
  mutate(
    outcome_label = unname(outcome_labels_s16[outcome]),
    outcome_label = factor(outcome_label, levels = outcome_order_s16)
  )
icc <- agreement$icc |>
  mutate(
    outcome_label = unname(outcome_labels_s16[outcome]),
    outcome_label = factor(outcome_label, levels = rev(outcome_order_s16))
  )
criterion_agreement <- agreement$agreement |>
  mutate(
    outcome_label = unname(outcome_labels_s16[outcome]),
    outcome_label = factor(outcome_label, levels = outcome_order_s16)
  )

utils::write.csv(
  response, file.path(source_dir, "s16_response_scores.csv"),
  row.names = FALSE, na = ""
)
utils::write.csv(
  criterion, file.path(source_dir, "s16_criterion_scores.csv"),
  row.names = FALSE, na = ""
)
utils::write.csv(
  icc, file.path(source_dir, "s16_icc_a1.csv"),
  row.names = FALSE, na = ""
)
utils::write.csv(
  icc, file.path(source_dir, "s16_response_level_icc.csv"),
  row.names = FALSE, na = ""
)
utils::write.csv(
  criterion_agreement,
  file.path(source_dir, "s16_criterion_level_agreement.csv"),
  row.names = FALSE, na = ""
)

plot_data <- response |>
  filter(
    is.finite(automated_score), is.finite(human_consensus),
    is.finite(difference), is.finite(average)
  )
smooth_data <- plot_data |>
  group_by(outcome, outcome_label) |>
  filter(
    n() >= 3L,
    stats::sd(human_consensus) > 0,
    stats::sd(automated_score) > 0
  ) |>
  ungroup()

cluster_boot_bias <- function(data, reps = 5000L, seed = 20260808L) {
  data <- data[is.finite(data$difference), , drop = FALSE]
  clusters <- unique(data$question_cluster)
  split_rows <- split(data, data$question_cluster)
  set.seed(seed)
  values <- replicate(reps, {
    sampled <- sample(clusters, length(clusters), replace = TRUE)
    boot <- bind_rows(split_rows[sampled])
    mean(boot$difference)
  })
  data.frame(
    mean_difference = mean(data$difference),
    conf_low = unname(stats::quantile(values, 0.025, na.rm = TRUE)),
    conf_high = unname(stats::quantile(values, 0.975, na.rm = TRUE)),
    mae = mean(abs(data$difference)),
    n = nrow(data),
    question_clusters = length(clusters)
  )
}

bias_summary <- bind_rows(lapply(seq_along(names(outcome_labels_s16)), function(i) {
  outcome <- names(outcome_labels_s16)[i]
  result <- cluster_boot_bias(
    plot_data[plot_data$outcome == outcome, , drop = FALSE],
    seed = 20260808L + i
  )
  result$outcome <- outcome
  result$outcome_label <- unname(outcome_labels_s16[outcome])
  result
})) |>
  mutate(outcome_label = factor(outcome_label, levels = rev(outcome_order_s16)))
utils::write.csv(
  bias_summary, file.path(source_dir, "s16_bias_summary.csv"),
  row.names = FALSE, na = ""
)

p_scatter <- ggplot(
  plot_data, aes(human_consensus, automated_score, colour = outcome_label)
) +
  geom_abline(slope = 1, intercept = 0, linetype = 2, colour = pal["mid"]) +
  geom_smooth(
    data = smooth_data,
    method = "lm", formula = y ~ x, se = TRUE,
    linewidth = 0.45, alpha = 0.12
  ) +
  geom_point(size = 1.3, alpha = 0.75) +
  facet_wrap(~outcome_label, ncol = 2, scales = "free") +
  scale_colour_manual(values = outcome_cols_s16, guide = "none") +
  scale_x_continuous(expand = expansion(mult = c(0.12, 0.12))) +
  scale_y_continuous(expand = expansion(mult = c(0.12, 0.16))) +
  labs(
    title = "Automated and three-annotator scores",
    x = "Three-annotator mean", y = "Automated score"
  ) +
  theme_nature(base_size = 7) +
  theme(
    strip.text = element_text(size = 6.2),
    plot.margin = margin(5, 5, 5, 5)
  )

p_difference <- ggplot(
  plot_data, aes(average, difference, colour = outcome_label)
) +
  geom_hline(yintercept = 0, linetype = 2, colour = pal["mid"]) +
  geom_smooth(
    method = "lm", formula = y ~ x, se = TRUE,
    linewidth = 0.45, alpha = 0.12
  ) +
  geom_point(size = 1.3, alpha = 0.75) +
  facet_wrap(~outcome_label, ncol = 2, scales = "free") +
  scale_colour_manual(values = outcome_cols_s16, guide = "none") +
  labs(
    title = "Score differences across the observed range",
    x = "Mean of automated and three-annotator scores",
    y = "Automated minus three-annotator mean"
  ) +
  theme_nature(base_size = 7) +
  theme(strip.text = element_text(size = 6.2))

p_bias <- ggplot(
  bias_summary, aes(mean_difference, outcome_label, colour = outcome_label)
) +
  geom_vline(xintercept = 0, linetype = 2, colour = pal["mid"]) +
  geom_errorbar(
    aes(xmin = conf_low, xmax = conf_high),
    orientation = "y", width = 0.15, linewidth = 0.5
  ) +
  geom_point(size = 1.8) +
  geom_text(
    aes(label = paste0("MAE ", sprintf("%.2f", mae), "; n=", n)),
    hjust = -0.08, size = 2.1, colour = pal["ink"]
  ) +
  scale_colour_manual(values = outcome_cols_s16, guide = "none") +
  scale_x_continuous(expand = expansion(mult = c(0.12, 0.45))) +
  labs(
    title = "Mean score difference",
    subtitle = "Question-cluster bootstrap 95% confidence intervals",
    x = "Automated minus three-annotator mean", y = NULL
  ) +
  theme_nature(base_size = 7) +
  theme(plot.margin = margin(5, 14, 5, 5))

p_icc <- ggplot(icc, aes(estimate, outcome_label, colour = type, shape = type)) +
  annotate(
    "rect", xmin = 0.75, xmax = Inf, ymin = -Inf, ymax = Inf,
    fill = pal["green_soft"], alpha = 0.4
  ) +
  geom_vline(xintercept = 0, linewidth = 0.3, colour = pal["mid"]) +
  geom_errorbar(
    aes(xmin = conf_low, xmax = conf_high),
    orientation = "y", width = 0.16, linewidth = 0.5
  ) +
  geom_point(size = 1.8) +
  scale_colour_manual(
    values = c(
      "Human mean reliability" = unname(pal["blue"]),
      "Automated-human" = unname(pal["coral"])
    )
  ) +
  coord_cartesian(xlim = c(-1, 1)) +
  labs(
    title = "Response-level agreement",
    x = "Intraclass correlation coefficient", y = NULL
  ) +
  theme_nature(base_size = 7) +
  theme(legend.position = "bottom", legend.title = element_blank())

top <- cowplot::plot_grid(
  p_scatter, p_difference, ncol = 2, labels = c("a", "b"),
  label_fontfamily = "Helvetica", label_fontface = "bold",
  label_size = hisle_font_size(9),
  rel_widths = c(1, 1)
)
bottom <- cowplot::plot_grid(
  p_bias, p_icc, ncol = 2, labels = c("c", "d"),
  label_fontfamily = "Helvetica", label_fontface = "bold",
  label_size = hisle_font_size(9),
  rel_widths = c(1, 1)
)
p16 <- cowplot::plot_grid(top, bottom, ncol = 1, rel_heights = c(1.45, 0.8))

ggplot2::ggsave(
  file.path(figure_dir, "Supplementary_Figure_S16.pdf"),
  p16, width = 183, height = 205, units = "mm", device = grDevices::pdf,
  useDingbats = FALSE
)
ggplot2::ggsave(
  file.path(figure_dir, "Supplementary_Figure_S16.svg"),
  p16, width = 183, height = 205, units = "mm", device = svglite::svglite
)
ggplot2::ggsave(
  file.path(figure_dir, "Supplementary_Figure_S16.png"),
  p16, width = 183, height = 205, units = "mm", dpi = 300,
  device = ragg::agg_png, background = "white"
)
ggplot2::ggsave(
  file.path(figure_dir, "Supplementary_Figure_S16.tiff"),
  p16, width = 183, height = 205, units = "mm", dpi = 600,
  device = ragg::agg_tiff, compression = "lzw", background = "white"
)

manifest <- list(
  annotators = c("annotator1", "annotator2", "annotator3"),
  input_files = lapply(names(s16_input_paths), function(input_name) {
    path <- s16_input_paths[[input_name]]
    list(
      role = input_name,
      path = repository_relative_path(path),
      sha256 = digest::digest(file = path, algo = "sha256")
    )
  }),
  retained_records = list(
    Chinese = c(4, 5, 43, 44),
    English = c(4, 5, 43, 44)
  ),
  excluded_records = list(
    reason = "The designated S16 inputs contain only Nos. 4, 5, 43 and 44.",
    Chinese = c(3, 13),
    English = c(3, 13)
  ),
  design = list(
    agentic_workflow = "three_agent",
    retrieval_condition = "state_informed",
    models = sort(unique(response$model))
  ),
  response_units = n_distinct(response$language, response$No, response$model),
  question_clusters = n_distinct(response$language, response$No),
  human_consensus = paste(
    "Arithmetic mean of scores from the three annotators; all three",
    "scores are required, with no incomplete-rater fallback"
  ),
  automated_score_source = repository_relative_path(
    s16_input_paths[["automated"]]
  ),
  icc = list(
    human_form = "ICC(2,3): two-way random-effects, absolute agreement, average measures",
    automated_human_form = "ICC(A,1): two-way mixed-effects, absolute agreement, single measure",
    analysis_unit = "Model response by outcome",
    confidence_interval = "Question-cluster percentile bootstrap",
    bootstrap_replicates = 5000
  )
)
jsonlite::write_json(
  manifest, file.path(artifact_dir, "s16_analysis_manifest.json"),
  pretty = TRUE, auto_unbox = TRUE
)

message("S16 analysis and figure files are in: ", artifact_dir)
