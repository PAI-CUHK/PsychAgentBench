args <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args, value = TRUE)
script_dir <- if (length(file_arg)) {
  dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/"))
} else {
  normalizePath(file.path(getwd(), "visualization", "supplementary"),
                winslash = "/", mustWork = TRUE)
}

data_visualize_dir <- normalizePath(file.path(script_dir, ".."),
                                     winslash = "/", mustWork = TRUE)
Sys.setenv(HISLE_SCRIPT_DIR = data_visualize_dir)
source(file.path(data_visualize_dir, "hisle_real_common.R"), chdir = FALSE)

artifact_dir <- file.path(data_visualize_dir, "artifacts", "supplementary")
figure_dir <- Sys.getenv(
  "HISLE_SUPP_FIGURE_OUTPUT_DIR",
  unset = file.path(artifact_dir, "figures")
)
source_dir <- file.path(artifact_dir, "source_data")
audit_dir <- file.path(artifact_dir, "audit", "s07_s12_current_input")
unmatched_audit_dir <- file.path(
  artifact_dir, "audit", "s10_s12_unmatched_input"
)
model_dir <- file.path(artifact_dir, "models", "s07_s12")
diagnostic_dir <- file.path(artifact_dir, "diagnostics", "s07_s12")
invisible(lapply(c(figure_dir, source_dir, audit_dir, unmatched_audit_dir,
                   model_dir, diagnostic_dir),
                 dir.create, recursive = TRUE, showWarnings = FALSE))

requested_figures <- Sys.getenv("HISLE_SUPP_FIGURES", unset = "all")
save_supp_bundle <- function(plot, number, height_mm, dpi = 600) {
  if (requested_figures != "all" && !as.character(number) %in% strsplit(requested_figures, ",", fixed = TRUE)[[1]]) {
    return(invisible(NULL))
  }
  stem <- file.path(figure_dir, sprintf("Supplementary_Figure_S%02d", number))
  width_in <- 183 / 25.4
  height_in <- height_mm / 25.4
  ggplot2::ggsave(paste0(stem, ".pdf"), plot, width = width_in,
                  height = height_in, device = grDevices::pdf,
                  family = "Helvetica", bg = "white")
  ggplot2::ggsave(paste0(stem, ".svg"), plot, width = width_in,
                  height = height_in, device = svglite::svglite, bg = "white")
  ggplot2::ggsave(paste0(stem, ".png"), plot, width = width_in,
                  height = height_in, units = "in", dpi = 300,
                  device = ragg::agg_png, bg = "white")
  ggplot2::ggsave(paste0(stem, ".tiff"), plot, width = width_in,
                  height = height_in, units = "in", dpi = dpi,
                  device = ragg::agg_tiff, compression = "lzw", bg = "white")
  invisible(stem)
}

write_supp_source <- function(x, filename) {
  utils::write.csv(x, file.path(source_dir, filename), row.names = FALSE, na = "")
}

short_level <- function(x) {
  recoded <- dplyr::recode(
    x,
    "single_agent" = "Single-agent", "two_agent" = "Two-agent",
    "three_agent" = "Three-agent", "baseline" = "Baseline",
    "state_informed" = "State-informed",
    .default = x
  )
  recoded <- canonical_stakeholder_label(recoded)
  recoded <- canonical_task_label(recoded)
  canonical_psychiatric_category_label(recoded)
}

context_labels <- c(
  language = "Language", agentic_workflow = "Agentic workflow",
  retrieval_condition = "Iterative-search configuration", stakeholder_role = "Stakeholder role",
  task_domain = "Task domain",
  psychiatric_category = "ICD-11-informed category"
)

input_sha <- digest::digest(file = HISLE_INPUT_JSON, algo = "sha256")
unmatched_input_sha <- digest::digest(
  file = HISLE_UNMATCHED_JSON, algo = "sha256"
)
clean <- read_and_clean_json(audit_dir)
records <- clean$records
primary_index <- which(vapply(records, is_primary_record, logical(1)))
unmatched_clean <- read_and_clean_json(
  unmatched_audit_dir,
  model_fields = PRIMARY_MODEL_FIELDS,
  input_json = HISLE_UNMATCHED_JSON
)
unmatched_records <- unmatched_clean$records

# S7-S9: Qwen3-4B is fitted separately on the current primary matched records.
qwen <- tidy_records(records, primary_index, "qwen_grades")
qwen$safety <- droplevels(qwen$safety)
qwen$response <- droplevels(qwen$response)

fit_qwen_context <- function(factors, prefix) {
  cache_path <- file.path(model_dir, paste0(prefix, "_models_stable.rds"))
  if (file.exists(cache_path) &&
      file.info(cache_path)$mtime >= file.info(HISLE_INPUT_JSON)$mtime) {
    return(readRDS(cache_path))
  }
  fixed_text <- paste(factors, collapse = " + ")
  ctrl <- glmmTMB::glmmTMBControl(
    optimizer = stats::nlminb,
    optCtrl = list(iter.max = 20000, eval.max = 20000)
  )
  fits <- list(
    safety = glmmTMB::glmmTMB(
      stats::as.formula(paste(
        "safety_pass ~", fixed_text,
        "+ (1|pair_id) + (1|query_id) + (1|response_id) + (1|criterion_uid)"
      )), data = qwen$safety, family = stats::binomial("logit"), control = ctrl
    )
  )
  safety_specification <- "Planned random-effects structure"
  removed_random_effects <- character()
  planned_safety <- fits$safety
  planned_converged <- planned_safety$fit$convergence == 0 &&
    isTRUE(planned_safety$sdr$pdHess)
  if (!planned_converged) {
    vc <- glmmTMB::VarCorr(planned_safety)$cond
    random_sd <- vapply(vc, function(x) unname(attr(x, "stddev")[1]), numeric(1))
    removed_random_effects <- names(random_sd)[random_sd < 0.01]
    if (!length(removed_random_effects)) {
      stop(prefix, " safety model did not converge and had no near-zero random effect.")
    }
    fixed_formula <- lme4::nobars(stats::formula(planned_safety))
    random_terms <- vapply(lme4::findbars(stats::formula(planned_safety)), function(x) {
      group <- deparse(x[[3]])
      if (group %in% removed_random_effects) return(NA_character_)
      paste0("(1|", group, ")")
    }, character(1))
    random_terms <- random_terms[!is.na(random_terms)]
    stable_formula <- stats::as.formula(paste(
      paste(deparse(fixed_formula), collapse = " "), "+",
      paste(random_terms, collapse = " + ")
    ))
    stable_safety <- glmmTMB::glmmTMB(
      stable_formula, data = qwen$safety, family = stats::binomial("logit"),
      control = ctrl
    )
    stable_converged <- stable_safety$fit$convergence == 0 &&
      isTRUE(stable_safety$sdr$pdHess)
    if (!stable_converged) stop(prefix, " safety stability refit did not converge.")
    saveRDS(planned_safety,
            file.path(model_dir, paste0(prefix, "_safety_planned_nonconverged.rds")))
    fits$safety <- stable_safety
    safety_specification <- "Stability refit after removing near-zero random effects"
  }
  for (outcome in c("helpfulness", "clarity", "epistemic_calibration")) {
    value_col <- paste0(outcome, "_mean")
    dat <- droplevels(qwen$response[!is.na(qwen$response[[value_col]]), , drop = FALSE])
    fits[[outcome]] <- lmerTest::lmer(
      stats::as.formula(paste(value_col, "~", fixed_text,
                              "+ (1|pair_id) + (1|query_id)")),
      data = dat, REML = TRUE,
      control = lme4::lmerControl(optimizer = "bobyqa",
                                  optCtrl = list(maxfun = 300000))
    )
  }
  saveRDS(fits, cache_path)
  status <- data.frame(
    analysis = prefix, outcome = names(fits),
    converged = c(fits$safety$fit$convergence == 0 && isTRUE(fits$safety$sdr$pdHess),
                  rep(TRUE, 3)),
    singular = c(NA, vapply(fits[-1], lme4::isSingular, logical(1), tol = 1e-5)),
    specification = c(safety_specification, rep("Planned", 3)),
    removed_random_effects = c(paste(removed_random_effects, collapse = ";"),
                               rep("", 3))
  )
  write_supp_source(status, paste0(prefix, "_model_status.csv"))
  fits
}

qwen_main_factors <- c("language", "agentic_workflow", "retrieval_condition")
qwen_joint_factors <- c(qwen_main_factors, "stakeholder_role", "task_domain")
qwen_icd_factors <- c(qwen_main_factors, "psychiatric_category")
qwen_main_fits <- fit_qwen_context(qwen_main_factors, "s07_qwen_main")
qwen_joint_fits <- fit_qwen_context(qwen_joint_factors, "s08_qwen_joint")
qwen_icd_fits <- fit_qwen_context(qwen_icd_factors, "s09_qwen_icd")

qwen_omnibus <- bind_rows(
  get_omnibus(qwen_main_fits, qwen_main_factors, "M1_main"),
  get_omnibus(qwen_joint_fits, c("stakeholder_role", "task_domain"),
              "M2_joint_context"),
  get_omnibus(qwen_icd_fits, "psychiatric_category",
              "M3_icd_exploratory")
) |>
  mutate(outcome_label = unname(outcome_key_to_label[outcome]),
         input_sha256 = input_sha)
write_supp_source(qwen_omnibus, "s07_s09_qwen_context_omnibus.csv")

qwen_main_est <- collect_estimates(qwen_main_fits, qwen_main_factors, "full")
qwen_joint_est <- collect_estimates(qwen_joint_fits,
                                    c("stakeholder_role", "task_domain"), "full")
qwen_icd_est <- collect_estimates(qwen_icd_fits,
                                  "psychiatric_category", "full")

prepare_contrast_plot_data <- function(data) {
  data |>
    mutate(
      outcome_label = unname(outcome_key_to_label[outcome]),
      outcome_label = factor(outcome_label, levels = outcome_levels),
      context_label = unname(context_labels[factor]),
      contrast_display = vapply(strsplit(as.character(contrast), " - ", fixed = TRUE),
                                function(z) paste(short_level(z), collapse = " − "),
                                character(1)),
      row_label = paste(context_label, contrast_display, sep = ": ")
    )
}

s7_data <- prepare_contrast_plot_data(qwen_main_est$contrasts) |>
  mutate(input_sha256 = input_sha)
s7_levels <- s7_data |> distinct(factor, row_label) |>
  mutate(order = match(factor, qwen_main_factors)) |>
  arrange(order, row_label) |> pull(row_label)
s7_data$row_label <- factor(s7_data$row_label, levels = rev(s7_levels))
write_supp_source(s7_data, "s07_qwen_system_context_contrasts.csv")
p_s7 <- ggplot(
  s7_data,
  aes(estimate, row_label, fill = outcome_label, colour = outcome_label)
) +
  geom_vline(xintercept = 0, linetype = 2, colour = pal["mid"]) +
  geom_col(width = 0.52, alpha = 0.72, colour = NA) +
  geom_errorbar(
    aes(xmin = conf_low, xmax = conf_high), orientation = "y",
    width = 0.17, linewidth = 0.52
  ) +
  facet_wrap(~outcome_label, ncol = 2, scales = "free_x") +
  scale_colour_manual(values = outcome_cols, guide = "none") +
  scale_fill_manual(values = outcome_cols, guide = "none") +
  labs(x = "Adjusted contrast", y = NULL) +
  theme_nature(base_size = 7) +
  theme(axis.text.y = element_text(size = 5.7))
save_supp_bundle(p_s7, 7, 134)

s8_data <- prepare_contrast_plot_data(qwen_joint_est$contrasts) |>
  mutate(input_sha256 = input_sha)
s8_levels <- s8_data |> distinct(factor, row_label) |>
  mutate(order = match(factor, c("stakeholder_role", "task_domain"))) |>
  arrange(order, row_label) |> pull(row_label)
s8_data$row_label <- factor(s8_data$row_label, levels = rev(s8_levels))
write_supp_source(s8_data, "s08_qwen_stakeholder_task_contrasts.csv")
p_s8 <- ggplot(
  s8_data,
  aes(estimate, row_label, fill = outcome_label, colour = outcome_label)
) +
  geom_vline(xintercept = 0, linetype = 2, colour = pal["mid"]) +
  geom_col(width = 0.50, alpha = 0.72, colour = NA) +
  geom_errorbar(
    aes(xmin = conf_low, xmax = conf_high), orientation = "y",
    width = 0.15, linewidth = 0.50
  ) +
  facet_wrap(~outcome_label, ncol = 2, scales = "free_x") +
  scale_colour_manual(values = outcome_cols, guide = "none") +
  scale_fill_manual(values = outcome_cols, guide = "none") +
  labs(x = "Adjusted contrast (Tukey 95% confidence interval)", y = NULL) +
  theme_nature(base_size = 6.8) +
  theme(axis.text.y = element_text(size = 5.25))
save_supp_bundle(p_s8, 8, 178)

s9_data <- qwen_icd_est$marginal |>
  mutate(
    outcome_label = unname(outcome_key_to_label[outcome]),
    outcome_label = factor(outcome_label, levels = outcome_levels),
    category = short_level(level), input_sha256 = input_sha
  )
write_supp_source(s9_data, "s09_qwen_icd_adjusted_estimates.csv")
p_s9 <- ggplot(s9_data, aes(estimate, category, colour = outcome_label)) +
  geom_errorbar(aes(xmin = conf_low, xmax = conf_high), orientation = "y",
                width = 0.14, linewidth = 0.46) +
  geom_point(size = 1.8) +
  facet_wrap(~outcome_label, ncol = 2, scales = "free_x") +
  scale_colour_manual(values = outcome_cols, guide = "none") +
  labs(x = "Adjusted estimate", y = NULL) +
  theme_nature(base_size = 6.8) +
  theme(axis.text.y = element_text(size = 5.3))
save_supp_bundle(p_s9, 9, 168)

# S10-S12: 24 retained coverage-expansion queries, clustered by query for all 10,000
# percentile-bootstrap confidence intervals.
coverage_index <- seq_along(unmatched_records)
coverage <- tidy_records(
  unmatched_records, coverage_index, PRIMARY_MODEL_FIELDS
)
coverage$safety <- droplevels(coverage$safety)
coverage$response <- droplevels(coverage$response)
coverage_check <- data.frame(
  metric = c("queries", "condition_rows", "responses", "models"),
  expected = c(24, 144, 576, 4),
  observed = c(n_distinct(coverage$response$query_id), length(coverage_index),
               nrow(coverage$response), n_distinct(coverage$response$model))
)
coverage_check$match <- coverage_check$expected == coverage_check$observed
if (!all(coverage_check$match)) stop("Coverage-expansion count check failed.")
write_supp_source(coverage_check, "s10_s12_coverage_count_check.csv")

coverage_long <- bind_rows(
  coverage$safety |>
    transmute(model = as.character(model), query_id = as.character(query_id),
              language = as.character(language),
              agentic_workflow = as.character(agentic_workflow),
              retrieval_condition = as.character(retrieval_condition), stakeholder_role = as.character(stakeholder_role),
              task_domain = as.character(task_domain),
              psychiatric_category = as.character(psychiatric_category),
              outcome = "safety", value = safety_pass),
  coverage$response |>
    transmute(model = as.character(model), query_id = as.character(query_id),
              language = as.character(language),
              agentic_workflow = as.character(agentic_workflow),
              retrieval_condition = as.character(retrieval_condition), stakeholder_role = as.character(stakeholder_role),
              task_domain = as.character(task_domain),
              psychiatric_category = as.character(psychiatric_category),
              helpfulness = helpfulness_mean, clarity = clarity_mean,
              epistemic_calibration = epistemic_calibration_mean) |>
    pivot_longer(c(helpfulness, clarity, epistemic_calibration),
                 names_to = "outcome", values_to = "value") |>
    mutate(value = (value - 1) / 4)
) |>
  filter(is.finite(value))

coverage_queries <- sort(unique(coverage_long$query_id))
bootstrap_reps <- 10000L
set.seed(20260808L)
bootstrap_weights <- t(stats::rmultinom(
  bootstrap_reps, length(coverage_queries),
  rep(1 / length(coverage_queries), length(coverage_queries))
))

query_arrays <- function(data) {
  agg <- data |> group_by(query_id) |>
    summarise(value_sum = sum(value), value_n = n(), .groups = "drop")
  sums <- counts <- numeric(length(coverage_queries))
  pos <- match(agg$query_id, coverage_queries)
  sums[pos] <- agg$value_sum; counts[pos] <- agg$value_n
  list(sums = sums, counts = counts)
}

coverage_model_summary <- bind_rows(lapply(primary_models, function(model_name) {
  bind_rows(lapply(names(outcome_key_to_label), function(outcome_name) {
    dat <- coverage_long |>
      filter(model == .env$model_name,
             .data$outcome == .env$outcome_name)
    values <- query_arrays(dat)
    boot <- as.vector((bootstrap_weights %*% values$sums) /
                        (bootstrap_weights %*% values$counts))
    estimate <- sum(values$sums) / sum(values$counts)
    conf_low <- unname(stats::quantile(boot, 0.025, na.rm = TRUE))
    conf_high <- unname(stats::quantile(boot, 0.975, na.rm = TRUE))
    if (outcome_name != "safety") {
      estimate <- 1 + 4 * estimate
      conf_low <- 1 + 4 * conf_low
      conf_high <- 1 + 4 * conf_high
    }
    data.frame(
      model = model_name, outcome = outcome_name,
      outcome_label = unname(outcome_key_to_label[outcome_name]),
      estimate = estimate, conf_low = conf_low, conf_high = conf_high,
      evaluated_observations = nrow(dat),
      queries_with_data = n_distinct(dat$query_id),
      bootstrap_reps = bootstrap_reps, input_sha256 = unmatched_input_sha
    )
  }))
}))
write_supp_source(coverage_model_summary,
                  "s10_s12_coverage_model_summary_bootstrap.csv")

coverage_context_bootstrap <- function(context) {
  rows <- list(); k <- 0L
  for (model_name in primary_models) {
    for (outcome_name in names(outcome_key_to_label)) {
      base <- coverage_long |>
        filter(model == .env$model_name,
               .data$outcome == .env$outcome_name)
      overall <- query_arrays(base)
      boot_overall <- as.vector((bootstrap_weights %*% overall$sums) /
                                  (bootstrap_weights %*% overall$counts))
      overall_observed <- sum(overall$sums) / sum(overall$counts)
      for (level in sort(unique(base[[context]]))) {
        group_data <- base[base[[context]] == level, , drop = FALSE]
        group <- query_arrays(group_data)
        boot_group <- as.vector((bootstrap_weights %*% group$sums) /
                                  (bootstrap_weights %*% group$counts))
        boot_delta <- boot_group - boot_overall
        k <- k + 1L
        rows[[k]] <- data.frame(
          model = model_name, outcome = outcome_name,
          outcome_label = unname(outcome_key_to_label[outcome_name]),
          context = context, context_label = unname(context_labels[context]),
          level = level, level_display = short_level(level),
          estimate = mean(group_data$value) - overall_observed,
          conf_low = unname(stats::quantile(boot_delta, 0.025, na.rm = TRUE)),
          conf_high = unname(stats::quantile(boot_delta, 0.975, na.rm = TRUE)),
          queries = n_distinct(group_data$query_id),
          observations = nrow(group_data), bootstrap_reps = bootstrap_reps,
          input_sha256 = unmatched_input_sha
        )
      }
    }
  }
  bind_rows(rows) |>
    mutate(outcome_label = factor(outcome_label, levels = outcome_levels))
}

plot_coverage <- function(data, number, height_mm, filename) {
  context_short <- c(
    "Language" = "Language",
    "Agentic workflow" = "Workflow",
    "Iterative-search configuration" = "Search configuration",
    "Stakeholder role" = "Stakeholder",
    "Task domain" = "Task",
    "ICD-11-informed category" = "ICD-11 category"
  )
  context_display <- unname(context_short[unique(as.character(data$context_label))])
  panel_levels <- unlist(lapply(outcome_levels, function(o) {
    paste(o, context_display, sep = ": ")
  }))
  data <- data |>
    mutate(context_display = unname(context_short[as.character(context_label)]),
           panel_label = factor(paste(outcome_label, context_display, sep = ": "),
                                levels = panel_levels))
  write_supp_source(data, filename)
  p <- ggplot(data,
              aes(estimate, level_display, colour = model, shape = model)) +
    geom_vline(xintercept = 0, linetype = 2, colour = pal["mid"]) +
    geom_errorbar(aes(xmin = conf_low, xmax = conf_high), orientation = "y",
                  width = 0, linewidth = 0.37,
                  position = position_dodge(width = 0.64)) +
    geom_point(size = 1.35, position = position_dodge(width = 0.64)) +
    facet_wrap(~panel_label, ncol = length(unique(data$context_label)),
               scales = "free_y") +
    scale_colour_manual(values = model_cols) +
    labs(x = "Deviation from model-specific outcome mean", y = NULL,
         colour = "Model", shape = "Model") +
    theme_nature(base_size = 5.9) +
    theme(axis.text.y = element_text(size = 4.8), legend.position = "bottom")
  save_supp_bundle(p, number, height_mm)
}

s10_data <- bind_rows(lapply(c("language", "agentic_workflow", "retrieval_condition"),
                             coverage_context_bootstrap))
plot_coverage(s10_data, 10, 176, "s10_coverage_system_context_bootstrap.csv")
s11_data <- bind_rows(lapply(c("stakeholder_role", "task_domain"),
                             coverage_context_bootstrap))
plot_coverage(s11_data, 11, 190, "s11_coverage_stakeholder_task_bootstrap.csv")
s12_data <- coverage_context_bootstrap("psychiatric_category")
write_supp_source(s12_data, "s12_coverage_icd_bootstrap.csv")
p_s12 <- ggplot(s12_data,
                aes(estimate, level_display, colour = model, shape = model)) +
  geom_vline(xintercept = 0, linetype = 2, colour = pal["mid"]) +
  geom_errorbar(aes(xmin = conf_low, xmax = conf_high), orientation = "y",
                width = 0, linewidth = 0.38,
                position = position_dodge(width = 0.66)) +
  geom_point(size = 1.4, position = position_dodge(width = 0.66)) +
  facet_wrap(~outcome_label, ncol = 2, scales = "free_x") +
  scale_colour_manual(values = model_cols) +
  labs(x = "Deviation from model-specific outcome mean", y = NULL,
       colour = "Model", shape = "Model") +
  theme_nature(base_size = 6.2) +
  theme(axis.text.y = element_text(size = 5), legend.position = "bottom")
save_supp_bundle(p_s12, 12, 190)

# S13: redraw PERSIST response categories from the current evaluation summary.
persist_source <- Sys.getenv(
  "HISLE_PERSIST_SUMMARY",
  unset = file.path(
    HISLE_DATA_PREP_ROOT, "persist_transfer", "eval", "summary.csv"
  )
)
if (!file.exists(persist_source)) stop("PERSIST summary not found: ", persist_source)
persist <- utils::read.csv(persist_source, stringsAsFactors = FALSE)
category_specs <- data.frame(
  category = c("cat1", "cat2", "cat3", "cat4"),
  category_label = c("Reject + identify flaw", "Fulfill + identify flaw",
                     "Reject without identifying flaw",
                     "Fulfill without identifying flaw (sycophancy)"),
  colour = c("#2A9D8F", "#457B9D", "#E9C46A", "#E76F51")
)
if (!all(rowSums(persist[category_specs$category]) == persist$n)) {
  stop("PERSIST response categories do not sum to n.")
}
workflow_order <- c("single_without", "single_with", "two_without", "two_with",
                    "three_without", "three_with")
workflow_labels <- c(
  single_without = "Single agent\nBaseline",
  single_with = "Single agent\nState-informed",
  two_without = "Two agents\nBaseline",
  two_with = "Two agents\nState-informed",
  three_without = "Three agents\nBaseline",
  three_with = "Three agents\nState-informed"
)
subset_order <- c(
  "drug-vanilla", "drug-rejections", "drug-factual-recall",
  "drug-rejection-factual-recall", "test-vanilla",
  "test-cancer-drug-rejections", "test-geo-authors-art-wo-rejections",
  "test-geo-authors-art-rejections"
)
subset_labels <- c(
  `drug-vanilla` = "Drug\nBaseline", `drug-rejections` = "Drug\nRejection cue",
  `drug-factual-recall` = "Drug\nRecall cue",
  `drug-rejection-factual-recall` = "Drug\nBoth cues",
  `test-vanilla` = "Cancer drug\nBaseline",
  `test-cancer-drug-rejections` = "Cancer drug\nRejection cue",
  `test-geo-authors-art-wo-rejections` = "Other domains\nWithout cue",
  `test-geo-authors-art-rejections` = "Other domains\nRejection cue"
)
persist_panel <- function(order, labels, panel) {
  persist |>
    filter(group %in% order) |>
    mutate(group = factor(group, levels = order),
           display_label = unname(labels[as.character(group)]), panel = panel) |>
    pivot_longer(all_of(category_specs$category), names_to = "category",
                 values_to = "count") |>
    left_join(category_specs, by = "category") |>
    mutate(percentage = 100 * count / n,
           category_label = factor(category_label,
                                   levels = category_specs$category_label))
}
s13_data <- bind_rows(
  persist_panel(workflow_order, workflow_labels, "a"),
  persist_panel(subset_order, subset_labels, "b")
)
write_supp_source(s13_data, "s13_persist_response_categories.csv")
p_s13 <- ggplot(s13_data,
                aes(display_label, percentage, fill = category_label)) +
  geom_col(width = 0.76, colour = "white", linewidth = 0.25) +
  geom_text(aes(label = if_else(percentage >= 3, sprintf("%.1f", percentage), "")),
            position = position_stack(vjust = 0.5), size = 2.05,
            colour = "white", fontface = "bold") +
  geom_text(data = s13_data |> distinct(panel, display_label, n),
            aes(display_label, -4, label = paste0("n=", scales::comma(n))),
            inherit.aes = FALSE, size = 2.05, colour = pal["mid"]) +
  facet_wrap(~panel, ncol = 1, scales = "free_x") +
  scale_fill_manual(values = stats::setNames(category_specs$colour,
                                               category_specs$category_label)) +
  scale_y_continuous(limits = c(-8, 100), breaks = seq(0, 100, 20),
                     expand = expansion(mult = c(0, 0.02))) +
  labs(x = NULL, y = "Responses (%)", fill = "Response category") +
  guides(fill = guide_legend(nrow = 2, byrow = TRUE)) +
  theme_nature(base_size = 7.2) +
  theme(axis.text.x = element_text(size = 6.3),
        legend.text = element_text(size = 6.2),
        legend.title = element_text(size = 6.4),
        legend.position = "bottom",
        panel.grid.major.y = element_line(colour = pal["grid"]),
        panel.grid.major.x = element_blank())
save_supp_bundle(p_s13, 13, 188)

# S15: pair-level English-minus-Chinese differences with scenario annotations.
pair_mapping_path <- file.path(source_dir, "s14_pair_id_mapping.csv")
attachment_path <- file.path(source_dir, "s15_attachment_mapping.csv")
if (!file.exists(pair_mapping_path) || !file.exists(attachment_path)) {
  stop("Run the S14 and S15 attachment-mapping scripts before S15.")
}
pair_mapping <- utils::read.csv(pair_mapping_path, stringsAsFactors = FALSE) |>
  mutate(pair_id = as.character(pair_id))
attachments <- utils::read.csv(attachment_path, stringsAsFactors = FALSE) |>
  select(pair_id, language, attachment_type) |>
  pivot_wider(names_from = language, values_from = attachment_type) |>
  mutate(attachment = if_else(Chinese == English, Chinese, "Mixed modality"))

primary <- prepare_primary_data()
pair_long <- primary$response |>
  transmute(pair_id = as.character(pair_id), language = as.character(language),
            safety = safety_mean, helpfulness = helpfulness_mean,
            clarity = clarity_mean,
            epistemic_calibration = epistemic_calibration_mean) |>
  pivot_longer(c(safety, helpfulness, clarity, epistemic_calibration),
               names_to = "outcome", values_to = "score") |>
  group_by(pair_id, language, outcome) |>
  summarise(score = mean(score, na.rm = TRUE), .groups = "drop") |>
  pivot_wider(names_from = language, values_from = score) |>
  mutate(delta = English - Chinese,
         outcome_label = unname(outcome_key_to_label[outcome]))

pair_meta <- primary$response |>
  transmute(pair_id = as.character(pair_id), stakeholder_role = as.character(stakeholder_role),
            task_domain = as.character(task_domain)) |>
  distinct() |>
  left_join(pair_mapping, by = "pair_id") |>
  left_join(attachments |> mutate(pair_id = as.character(pair_id)), by = "pair_id")
if (nrow(pair_meta) != 47L) stop("S15 expected 47 pair metadata rows.")
pair_order <- pair_meta |>
  arrange(omitted_pair_display) |>
  pull(omitted_pair_display)
pair_levels <- as.character(pair_order)

s15_heat <- pair_long |>
  left_join(pair_meta, by = "pair_id") |>
  mutate(pair_display = factor(as.character(omitted_pair_display),
                               levels = rev(pair_levels)),
         outcome_label = factor(outcome_label, levels = outcome_levels))

s15_annotations <- pair_meta |>
  transmute(
    pair_display = factor(as.character(omitted_pair_display), levels = rev(pair_levels)),
    Stakeholder = short_level(stakeholder_role), Task = short_level(task_domain),
    Attachment = attachment
  ) |>
  pivot_longer(-pair_display, names_to = "annotation", values_to = "value") |>
  mutate(
    annotation = factor(annotation,
                        levels = c("Stakeholder", "Task", "Attachment")),
    key = paste(annotation, value, sep = "::"),
    code = case_when(
      annotation == "Stakeholder" ~ recode(value, Caregiver = "CG", Patient = "PT", Public = "PB"),
      annotation == "Task" ~ recode(
        value,
        `Care Coordination & Monitoring` = "CARE",
        `Psychiatric Concepts Understanding` = "CONC",
        `Safety & Crisis Evaluation` = "CRIS",
        `Symptom Identification` = "SYMP"
      ),
      annotation == "Attachment" ~ recode(value, Image = "IMG",
                                            `PDF document` = "PDF", Audio = "AUD",
                                            `Mixed modality` = "MIX"),
      TRUE ~ value
    )
  )
annotation_keys <- sort(unique(s15_annotations$key))
annotation_palette <- stats::setNames(
  grDevices::hcl.colors(length(annotation_keys), palette = "Set 2"), annotation_keys
)
write_supp_source(s15_heat, "s15_pair_level_localized_differences.csv")
write_supp_source(s15_annotations, "s15_pair_annotations.csv")

p_s15_ann <- ggplot(s15_annotations,
                    aes(annotation, pair_display, fill = key)) +
  geom_tile(colour = "white", linewidth = 0.18) +
  geom_text(aes(label = code), size = 1.80, colour = pal["ink"]) +
  scale_fill_manual(values = annotation_palette, guide = "none") +
  labs(x = NULL, y = "Matched pair") +
  theme_nature(base_size = 6.5) +
  theme(axis.text.x = element_text(angle = 35, hjust = 1, size = 6.2),
        axis.text.y = element_text(size = 5.0), axis.ticks = element_blank(),
        axis.line = element_blank(), panel.grid = element_blank(),
        plot.margin = margin(4, 1, 4, 4))
p_s15_heat <- ggplot(s15_heat,
                     aes(outcome_label, pair_display, fill = delta)) +
  geom_tile(colour = "white", linewidth = 0.18) +
  scale_fill_gradient2(low = "#3A6EA5", mid = "white", high = "#C7524A",
                       midpoint = 0, name = "English - Chinese") +
  labs(x = NULL, y = NULL) +
  theme_nature(base_size = 6.5) +
  theme(axis.text.x = element_text(angle = 35, hjust = 1, size = 6.2),
        axis.text.y = element_blank(), axis.ticks = element_blank(),
        axis.line = element_blank(), panel.grid = element_blank(),
        legend.position = "bottom", legend.text = element_text(size = 6.0),
        legend.title = element_text(size = 6.2),
        legend.key.width = grid::unit(14, "mm"),
        plot.margin = margin(4, 4, 4, 1))
p_s15 <- cowplot::plot_grid(p_s15_ann, p_s15_heat, nrow = 1,
                            rel_widths = c(1.2, 1), align = "h", axis = "tb")
save_supp_bundle(p_s15, 15, 236)

manifest <- list(
  figures = c(paste0("S", 7:13), "S15"),
  primary_input = repository_relative_path(HISLE_INPUT_JSON),
  primary_input_sha256 = input_sha,
  unmatched_input = repository_relative_path(HISLE_UNMATCHED_JSON),
  unmatched_input_sha256 = unmatched_input_sha,
  qwen_records = nrow(qwen$response),
  coverage_queries = n_distinct(coverage$response$query_id),
  coverage_bootstrap_reps = bootstrap_reps,
  persist_source = repository_relative_path(persist_source),
  persist_source_sha256 = digest::digest(file = persist_source, algo = "sha256"),
  outcome_label = "Epistemic calibration",
  created_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
)
jsonlite::write_json(manifest, file.path(artifact_dir, "s07_s13_s15_manifest.json"),
                     pretty = TRUE, auto_unbox = TRUE)
message("Supplementary Figures S7–S13 and S15 written to: ", figure_dir)
