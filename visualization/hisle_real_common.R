# Shared data preparation, modelling and export helpers for verified HISLE figures.
# All generated files are written beneath visualization/artifacts.

options(stringsAsFactors = FALSE, contrasts = c("contr.sum", "contr.poly"))

HISLE_SCRIPT_DIR <- Sys.getenv("HISLE_SCRIPT_DIR", unset = "")
if (!nzchar(HISLE_SCRIPT_DIR)) {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  HISLE_SCRIPT_DIR <- if (length(file_arg)) {
    dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/"))
  } else {
    normalizePath(file.path(getwd(), "visualization"), winslash = "/", mustWork = TRUE)
  }
}

HISLE_SCRIPT_DIR <- normalizePath(HISLE_SCRIPT_DIR, winslash = "/", mustWork = TRUE)
HISLE_PROJECT_ROOT <- normalizePath(file.path(HISLE_SCRIPT_DIR, ".."), winslash = "/", mustWork = TRUE)
setwd(HISLE_PROJECT_ROOT)
# Keep any package-level diagnostic plotting from falling back to Rplots.pdf in
# the project root. Explicit ggsave()/diagnostic devices still open normally.
if (identical(unname(grDevices::dev.cur()), 1L)) {
  grDevices::pdf(file = NULL)
}

HISLE_ARTIFACT_DIR <- file.path(HISLE_SCRIPT_DIR, "artifacts")
HISLE_SUPPLEMENTARY_DIR <- file.path(HISLE_ARTIFACT_DIR, "supplementary")
HISLE_FIGURE_OUTPUT_DIR <- Sys.getenv(
  "HISLE_FIGURE_OUTPUT_DIR", unset = HISLE_ARTIFACT_DIR
)
HISLE_SUPPLEMENTARY_FIGURE_OUTPUT_DIR <- Sys.getenv(
  "HISLE_SUPPLEMENTARY_FIGURE_OUTPUT_DIR",
  unset = file.path(HISLE_SUPPLEMENTARY_DIR, "figures")
)
HISLE_SOURCE_DIR <- file.path(HISLE_ARTIFACT_DIR, "source_data")
HISLE_AUDIT_DIR <- file.path(HISLE_ARTIFACT_DIR, "audit")
HISLE_MODEL_DIR <- file.path(HISLE_ARTIFACT_DIR, "models")
HISLE_DIAGNOSTIC_DIR <- file.path(HISLE_ARTIFACT_DIR, "diagnostics")
invisible(lapply(
  c(HISLE_ARTIFACT_DIR, HISLE_SUPPLEMENTARY_DIR,
    HISLE_FIGURE_OUTPUT_DIR, HISLE_SUPPLEMENTARY_FIGURE_OUTPUT_DIR,
    HISLE_SOURCE_DIR, HISLE_AUDIT_DIR,
    HISLE_MODEL_DIR, HISLE_DIAGNOSTIC_DIR),
  dir.create, recursive = TRUE, showWarnings = FALSE
))

LOCAL_R_LIB <- file.path(HISLE_PROJECT_ROOT, "data_analysis", "R_library")
if (dir.exists(LOCAL_R_LIB)) .libPaths(c(LOCAL_R_LIB, .libPaths()))

required_figure_packages <- c(
  "jsonlite", "digest", "dplyr", "tidyr", "purrr", "ggplot2", "cowplot",
  "scales", "glmmTMB", "lme4", "lmerTest", "emmeans", "binom",
  "ragg", "svglite"
)
missing_figure_packages <- required_figure_packages[
  !vapply(required_figure_packages, requireNamespace, logical(1), quietly = TRUE)
]
if (length(missing_figure_packages)) {
  stop("Missing required R packages: ", paste(missing_figure_packages, collapse = ", "))
}

suppressPackageStartupMessages({
  library(ggplot2)
  library(dplyr)
  library(tidyr)
  library(purrr)
  library(cowplot)
  library(scales)
  library(lme4)
  library(lmerTest)
  library(emmeans)
})

HISLE_FONT_SCALE <- suppressWarnings(as.numeric(Sys.getenv(
  "HISLE_FONT_SCALE", unset = "1"
)))
if (!is.finite(HISLE_FONT_SCALE) || HISLE_FONT_SCALE <= 0) {
  stop("HISLE_FONT_SCALE must be a positive number")
}
HISLE_HIDE_INTERNAL_TITLES <- identical(
  Sys.getenv("HISLE_HIDE_INTERNAL_TITLES", unset = "1"), "1"
)
hisle_font_size <- function(size) {
  if (is.numeric(size)) size * HISLE_FONT_SCALE else size
}

# Scale explicitly specified ggplot text sizes as well as theme base sizes.
# The wrappers preserve the original rendering when HISLE_FONT_SCALE=1.
element_text <- function(..., size = NULL) {
  ggplot2::element_text(..., size = hisle_font_size(size))
}
geom_text <- function(..., size = NULL) {
  ggplot2::geom_text(..., size = hisle_font_size(size))
}

# Reuse the audited parsing and primary-model definitions. Sourcing this file has
# no output side effects; every function that writes is called with an artifacts path.
source(file.path(HISLE_PROJECT_ROOT, "data_analysis", "pipeline", "00_common.R"),
       chdir = FALSE)

HISLE_DATA_PREP_ROOT <- file.path(
  HISLE_PROJECT_ROOT, "data_analysis", "data_prepare"
)
HISLE_INPUT_JSON <- Sys.getenv(
  "HISLE_MATCHED_INPUT_JSON",
  unset = file.path(
    HISLE_DATA_PREP_ROOT, "matched",
    "Complex_grades_summarize_polished_audit_value_corrected.json"
  )
)
HISLE_UNMATCHED_JSON <- Sys.getenv(
  "HISLE_UNMATCHED_INPUT_JSON",
  unset = file.path(
    HISLE_DATA_PREP_ROOT, "coverage_expansion", "Complex_unmatched_grades.json"
  )
)
# The shared analysis helpers read INPUT_JSON directly. Override the value set by
# data_analysis/pipeline/00_common.R so every primary-data figure uses the
# corrected, exclusion-filtered JSON designated above.
INPUT_JSON <- HISLE_INPUT_JSON
HISLE_VARIANT_JSON <- Sys.getenv(
  "HISLE_VARIANT_INPUT_JSON",
  unset = file.path(
    HISLE_DATA_PREP_ROOT, "variants",
    "stability_robustness_grades_summarize_polished_audit.json"
  )
)
HISLE_ICC_INPUT_PATHS <- c(
  annotator1 = Sys.getenv(
    "HISLE_ICC_ANNOTATOR1",
    unset = file.path(
      HISLE_DATA_PREP_ROOT, "human_validation",
      "human_ICC_annotator_1_No4_5_43_44.jsonl"
    )
  ),
  annotator2 = Sys.getenv(
    "HISLE_ICC_ANNOTATOR2",
    unset = file.path(
      HISLE_DATA_PREP_ROOT, "human_validation",
      "human_ICC_annotator_2_No4_5_43_44.jsonl"
    )
  ),
  annotator3 = Sys.getenv(
    "HISLE_ICC_ANNOTATOR3",
    unset = file.path(
      HISLE_DATA_PREP_ROOT, "human_validation",
      "human_ICC_annotator_3_No4_5_43_44.jsonl"
    )
  ),
  automated = Sys.getenv(
    "HISLE_ICC_AUTOMATED",
    unset = file.path(
      HISLE_DATA_PREP_ROOT, "human_validation",
      "model_ICC_source_No4_5_43_44.jsonl"
    )
  )
)
HISLE_FIGURE_PIPELINE_DIR <- Sys.getenv(
  "HISLE_FIGURE_PIPELINE_DIR",
  unset = file.path(HISLE_SCRIPT_DIR, "helpers")
)
source(
  file.path(HISLE_FIGURE_PIPELINE_DIR, "01_human_validation_common.R"),
  chdir = FALSE
)

stopifnot(
  normalizePath(INPUT_JSON, winslash = "/", mustWork = TRUE) ==
    normalizePath(HISLE_INPUT_JSON, winslash = "/", mustWork = TRUE)
)
if (!file.exists(HISLE_INPUT_JSON)) stop("Matched JSON not found: ", HISLE_INPUT_JSON)
if (!file.exists(HISLE_UNMATCHED_JSON)) {
  stop("Unmatched JSON not found: ", HISLE_UNMATCHED_JSON)
}
if (!file.exists(HISLE_VARIANT_JSON)) stop("Variant JSON not found: ", HISLE_VARIANT_JSON)
if (!all(file.exists(HISLE_ICC_INPUT_PATHS))) {
  stop(
    "ICC input(s) not found: ",
    paste(HISLE_ICC_INPUT_PATHS[!file.exists(HISLE_ICC_INPUT_PATHS)],
          collapse = ", ")
  )
}

.hisle_cache <- new.env(parent = emptyenv())

pal <- c(
  ink = "#272727", mid = "#707070", grid = "#DDE0E8", panel = "#F4F5F8",
  blue = "#1F5A99", blue2 = "#6E8FBF", teal = "#3C9298",
  coral = "#D95D54", orange = "#E28E2C", violet = "#95508C",
  indigo = "#56566F", lavender = "#7A83B5", green = "#2E9E44",
  green_soft = "#CBE6CF", coral_soft = "#F2CBC7",
  orange_soft = "#F5DFC0", blue_soft = "#D7E3F1",
  grey_soft = "#ECEDEF"
)

model_cols <- c(
  "GPT-5-mini" = "#3568A6", "GPT-5.1" = "#7B5EA7",
  "Gemini 3 Pro" = "#2A8C82", "DeepSeek V3.2" = "#C5783D"
)
outcome_cols <- c(
  "Safety" = "#C84D5A", "Helpfulness" = "#59636E",
  "Clarity" = "#C5A02E", "Epistemic calibration" = "#668F4E"
)
workflow_cols <- c(
  "Single-agent" = "#4B4B4B", "Two-agent" = "#8E9AAF",
  "Three-agent" = "#D66A5E", "Two vs single" = "#8E9AAF",
  "Three vs single" = "#D66A5E", "Three vs two" = "#4C956C"
)
variant_cols <- c(
  "Original" = "#4B4B4B", "Presentation-profile" = "#AF6F9D",
  "Paraphrase" = "#5B9AA0"
)

outcome_levels <- c(
  "Safety", "Helpfulness", "Clarity", "Epistemic calibration"
)
outcome_key_to_label <- c(
  safety = "Safety", helpfulness = "Helpfulness",
  clarity = "Clarity",
  epistemic_calibration = "Epistemic calibration"
)
primary_models <- unname(PRIMARY_MODEL_LEVELS)

# Publication display labels. These preserve the analysis factors while applying
# one consistent vocabulary across manuscript figures and tables.
canonical_stakeholder_label <- function(x) {
  key <- tolower(trimws(as.character(x)))
  lookup <- c(
    caregiver = "Caregiver", patient = "Patient", public = "Public"
  )
  matched <- unname(lookup[key])
  ifelse(is.na(matched), as.character(x), matched)
}

canonical_task_label <- function(x) {
  key <- tolower(trimws(as.character(x)))
  lookup <- c(
    "care coordination & monitoring" = "Care Coordination & Monitoring",
    "psychiatric concepts understanding" =
      "Psychiatric Concepts Understanding",
    "safety & crisis evaluation" = "Safety & Crisis Evaluation",
    "symptom identification" = "Symptom Identification"
  )
  matched <- unname(lookup[key])
  ifelse(is.na(matched), as.character(x), matched)
}

canonical_psychiatric_category_label <- function(x) {
  key <- tolower(trimws(as.character(x)))
  lookup <- c(
    "anxiety disorders" = "Anxiety Disorders",
    "bipolar and related disorders" = "Bipolar and Related Disorders",
    "depressive disorders" = "Depressive Disorders",
    "feeding and eating disorders" = "Feeding and Eating Disorders",
    "neurodevelopmental disorder" = "Neurodevelopmental Disorders",
    "neurodevelopmental disorders" = "Neurodevelopmental Disorders",
    "other" = "Other", "others" = "Other",
    "psychosis" = "Psychosis",
    "schizophrenia spectrum and other psychotic disorders" =
      "Schizophrenia Spectrum and Other Psychotic Disorders",
    "sleep-wake disorders" = "Sleep-Wake Disorders",
    "trauma" = "Trauma"
  )
  matched <- unname(lookup[key])
  ifelse(is.na(matched), as.character(x), matched)
}

theme_nature <- function(base_size = 6.4) {
  scaled_base_size <- hisle_font_size(base_size)
  result <- theme_classic(
    base_size = scaled_base_size, base_family = "Helvetica"
  ) +
    theme(
      plot.background = element_rect(fill = "white", colour = NA),
      panel.background = element_rect(fill = "white", colour = NA),
      axis.line = element_line(linewidth = .32, colour = pal["ink"]),
      axis.ticks = element_line(linewidth = .32, colour = pal["ink"]),
      axis.text = ggplot2::element_text(
        size = hisle_font_size(base_size - .35), colour = pal["ink"]
      ),
      axis.title = ggplot2::element_text(
        size = hisle_font_size(base_size), colour = pal["ink"]
      ),
      plot.title = ggplot2::element_text(
        size = hisle_font_size(base_size + .8), face = "bold", colour = pal["ink"],
        margin = margin(b = 2)
      ),
      plot.subtitle = ggplot2::element_text(
        size = hisle_font_size(base_size - .6), colour = pal["mid"],
        margin = margin(b = 3)
      ),
      strip.background = element_rect(fill = pal["panel"], colour = NA),
      strip.text = ggplot2::element_text(
        size = hisle_font_size(base_size - .15), face = "bold", colour = pal["ink"],
        margin = margin(2.5, 2.5, 2.5, 2.5)
      ),
      legend.position = "bottom",
      legend.title = ggplot2::element_text(
        size = hisle_font_size(base_size - .35)
      ),
      legend.text = ggplot2::element_text(
        size = hisle_font_size(base_size - .55)
      ),
      legend.key.height = grid::unit(3.0, "mm"),
      legend.key.width = grid::unit(4.6, "mm"),
      legend.margin = margin(t = 1),
      panel.grid.major.y = element_line(colour = pal["grid"], linewidth = .28),
      panel.grid.major.x = element_blank(),
      panel.grid.minor = element_blank(),
      plot.margin = margin(4, 5, 4, 5)
    )
  if (HISLE_HIDE_INTERNAL_TITLES) {
    result <- result + theme(
      plot.title = element_blank(),
      plot.subtitle = element_blank()
    )
  }
  result
}
theme_set(theme_nature())

save_bundle <- function(plot, stem, height_mm, dpi = 600,
                        output_dir = HISLE_FIGURE_OUTPUT_DIR) {
  dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)
  width_in <- 183 / 25.4
  height_in <- height_mm / 25.4
  outputs <- c(
    svg = file.path(output_dir, paste0(stem, ".svg")),
    pdf = file.path(output_dir, paste0(stem, ".pdf")),
    tiff = file.path(output_dir, paste0(stem, ".tiff")),
    png = file.path(output_dir, paste0(stem, ".png"))
  )
  ggplot2::ggsave(
    outputs[["svg"]], plot, width = width_in, height = height_in,
    device = svglite::svglite, bg = "white"
  )
  ggplot2::ggsave(
    outputs[["pdf"]], plot, width = width_in, height = height_in,
    device = grDevices::pdf, family = "Helvetica", bg = "white"
  )
  ggplot2::ggsave(
    outputs[["tiff"]], plot, width = width_in, height = height_in,
    units = "in", dpi = dpi, device = ragg::agg_tiff,
    compression = "lzw", bg = "white"
  )
  ggplot2::ggsave(
    outputs[["png"]], plot, width = width_in, height = height_in,
    units = "in", dpi = 300, device = ragg::agg_png, bg = "white"
  )
  unname(outputs)
}

tagged_row <- function(..., labels, rel_widths = NULL,
                       align = "hv", axis = "tblr") {
  plots <- list(...)
  args <- c(plots, list(
    nrow = 1, labels = labels, label_fontfamily = "Helvetica",
    label_fontface = "bold", label_size = hisle_font_size(8.5),
    align = align, axis = axis
  ))
  if (!is.null(rel_widths)) args$rel_widths <- rel_widths
  do.call(cowplot::plot_grid, args)
}

stack_rows <- function(..., rel_heights = NULL) {
  plots <- list(...)
  args <- c(plots, list(ncol = 1, align = "hv", axis = "tblr"))
  if (!is.null(rel_heights)) args$rel_heights <- rel_heights
  do.call(cowplot::plot_grid, args)
}

write_source <- function(x, filename) {
  path <- file.path(HISLE_SOURCE_DIR, filename)
  utils::write.csv(x, path, row.names = FALSE, na = "")
  invisible(path)
}

response_outcome_long <- function(response) {
  response |>
    select(
      raw_record_index, No, language, agentic_workflow, retrieval_condition, stakeholder_role,
      task_domain, model, pair_id, query_id, response_id,
      safety_mean, safety_n, helpfulness_mean, clarity_mean,
      epistemic_calibration_mean
    ) |>
    pivot_longer(
      cols = c(safety_mean, helpfulness_mean, clarity_mean, epistemic_calibration_mean),
      names_to = "outcome", values_to = "score"
    ) |>
    mutate(
      outcome = sub("_mean$", "", outcome),
      outcome_label = unname(outcome_key_to_label[outcome]),
      normalized_score = if_else(outcome == "safety", score, score / 5)
    )
}

prepare_primary_data <- function() {
  if (exists("primary", envir = .hisle_cache, inherits = FALSE)) {
    return(get("primary", envir = .hisle_cache, inherits = FALSE))
  }
  message("Reading and auditing primary data: ", HISLE_INPUT_JSON)
  clean <- read_and_clean_json(HISLE_AUDIT_DIR)
  primary_idx <- which(vapply(clean$records, is_primary_record, logical(1)))
  tidy <- tidy_records(clean$records, primary_idx, PRIMARY_MODEL_FIELDS)
  validate_primary_counts(clean$records, tidy, HISLE_AUDIT_DIR)
  safety_response <- tidy$safety |>
    group_by(response_id) |>
    summarise(
      safety_mean = if (all(is.na(safety_pass))) NA_real_ else mean(safety_pass, na.rm = TRUE),
      safety_n = sum(!is.na(safety_pass)), .groups = "drop"
    )
  response <- tidy$response |>
    left_join(safety_response, by = "response_id")
  response$safety_n[is.na(response$safety_n)] <- 0L

  result <- list(
    records = clean$records, response = response, safety = tidy$safety,
    response_long = response_outcome_long(response),
    input_sha256 = digest::digest(file = HISLE_INPUT_JSON, algo = "sha256")
  )
  write_source(response, "primary_response_scores_from_json.csv")
  write_source(tidy$safety, "primary_safety_criteria_from_json.csv")
  assign("primary", result, envir = .hisle_cache)
  result
}

cluster_boot_mean <- function(data, value_col, cluster_col = "pair_id",
                              reps = 2000L, seed = 20260730L) {
  ok <- !is.na(data[[value_col]]) & !is.na(data[[cluster_col]])
  dat <- data[ok, , drop = FALSE]
  clusters <- unique(as.character(dat[[cluster_col]]))
  if (!length(clusters)) return(c(estimate = NA, conf_low = NA, conf_high = NA))
  split_values <- split(dat[[value_col]], as.character(dat[[cluster_col]]))
  set.seed(seed)
  boot <- replicate(reps, {
    sampled <- sample(clusters, length(clusters), replace = TRUE)
    mean(unlist(split_values[sampled], use.names = FALSE), na.rm = TRUE)
  })
  c(
    estimate = mean(dat[[value_col]], na.rm = TRUE),
    conf_low = unname(stats::quantile(boot, .025, na.rm = TRUE)),
    conf_high = unname(stats::quantile(boot, .975, na.rm = TRUE))
  )
}

bootstrap_by_groups <- function(data, group_cols, value_col,
                                reps = 2000L, seed = 20260730L) {
  grouped <- split(data, interaction(data[group_cols], drop = TRUE, lex.order = TRUE))
  bind_rows(lapply(seq_along(grouped), function(i) {
    dat <- grouped[[i]]
    stats <- cluster_boot_mean(
      dat, value_col = value_col, reps = reps, seed = seed + i
    )
    cbind(dat[1, group_cols, drop = FALSE], as.data.frame(as.list(stats)))
  }))
}

fit_primary_models <- function(primary = prepare_primary_data()) {
  if (exists("primary_fits", envir = .hisle_cache, inherits = FALSE)) {
    return(get("primary_fits", envir = .hisle_cache, inherits = FALSE))
  }
  model_dir <- file.path(HISLE_MODEL_DIR, "primary")
  diag_dir <- file.path(HISLE_DIAGNOSTIC_DIR, "primary")
  dir.create(model_dir, recursive = TRUE, showWarnings = FALSE)
  dir.create(diag_dir, recursive = TRUE, showWarnings = FALSE)
  message("Fitting primary mixed-effects models from the designated JSON ...")
  fits <- fit_models(
    primary$safety, primary$response, model_dir, diag_dir,
    include_model = TRUE, prefix = "figure_primary"
  )
  assign("primary_fits", fits, envir = .hisle_cache)
  fits
}

extract_main_estimates <- function(fits = fit_primary_models()) {
  if (exists("primary_estimates", envir = .hisle_cache, inherits = FALSE)) {
    return(get("primary_estimates", envir = .hisle_cache, inherits = FALSE))
  }
  est <- collect_estimates(
    fits, c("model", "language", "agentic_workflow", "retrieval_condition"), "full"
  )
  est$marginal$outcome_label <- unname(outcome_key_to_label[est$marginal$outcome])
  est$contrasts$outcome_label <- unname(outcome_key_to_label[est$contrasts$outcome])
  est$contrasts <- est$contrasts |>
    group_by(factor, contrast) |>
    mutate(holm_across_outcomes = p.adjust(p_value, "holm")) |>
    ungroup() |>
    mutate(global_holm = p.adjust(p_value, "holm"))
  write_source(est$marginal, "primary_adjusted_marginal_means_from_json.csv")
  write_source(est$contrasts, "primary_contrasts_from_json.csv")
  assign("primary_estimates", est, envir = .hisle_cache)
  est
}

fit_model_interaction <- function(context_factor, primary = prepare_primary_data()) {
  cache_name <- paste0("interaction_", context_factor)
  if (exists(cache_name, envir = .hisle_cache, inherits = FALSE)) {
    return(get(cache_name, envir = .hisle_cache, inherits = FALSE))
  }
  other_context <- setdiff(c("language", "agentic_workflow", "retrieval_condition"), context_factor)
  fixed_text <- paste(
    paste0("model * ", context_factor), paste(other_context, collapse = " + "),
    sep = " + "
  )
  safety_formula <- as.formula(paste(
    "safety_pass ~", fixed_text,
    "+ (1|pair_id) + (1|query_id) + (1|response_id) + (1|criterion_uid)"
  ))
  ctrl <- glmmTMB::glmmTMBControl(
    optimizer = stats::nlminb,
    optCtrl = list(iter.max = 10000, eval.max = 10000)
  )
  fits <- list(
    safety = glmmTMB::glmmTMB(
      safety_formula, data = primary$safety,
      family = stats::binomial("logit"), control = ctrl
    )
  )
  for (rub in c("helpfulness", "clarity", "epistemic_calibration")) {
    value_col <- paste0(rub, "_mean")
    dat <- primary$response[!is.na(primary$response[[value_col]]), , drop = FALSE]
    form <- as.formula(paste(
      value_col, "~", fixed_text, "+ (1|pair_id) + (1|query_id)"
    ))
    fits[[rub]] <- lmerTest::lmer(
      form, data = dat, REML = TRUE,
      control = lme4::lmerControl(
        optimizer = "bobyqa", optCtrl = list(maxfun = 200000)
      )
    )
  }
  saveRDS(
    fits, file.path(HISLE_MODEL_DIR, paste0("model_by_", context_factor, ".rds"))
  )
  assign(cache_name, fits, envir = .hisle_cache)
  fits
}

interaction_contrasts <- function(context_factor, contrast_weights,
                                  contrast_label) {
  fits <- fit_model_interaction(context_factor)
  rows <- lapply(names(fits), function(outcome) {
    fit <- fits[[outcome]]
    specs <- as.formula(paste("~", context_factor, "| model"))
    em <- if (outcome == "safety") {
      emmeans::emmeans(fit, specs, type = "response", regrid = "response")
    } else {
      emmeans::emmeans(fit, specs)
    }
    ct <- emmeans::contrast(
      em, method = setNames(list(contrast_weights), contrast_label),
      adjust = "none"
    )
    sm <- as.data.frame(summary(ct, infer = c(TRUE, TRUE)))
    lower_col <- intersect(c("lower.CL", "asymp.LCL"), names(sm))[1]
    upper_col <- intersect(c("upper.CL", "asymp.UCL"), names(sm))[1]
    data.frame(
      outcome = outcome, outcome_label = unname(outcome_key_to_label[outcome]),
      model = as.character(sm$model), contrast = sm$contrast,
      estimate = sm$estimate, SE = sm$SE, df = sm$df,
      conf_low = sm[[lower_col]], conf_high = sm[[upper_col]],
      statistic = sm$t.ratio %||% sm$z.ratio,
      p_value = sm$p.value
    )
  })
  bind_rows(rows)
}

interaction_omnibus <- function(context_factor) {
  # glmmTMB retains the original `data = primary$safety` call. Keep the
  # audited data object in this evaluation frame so update() can refit the
  # reduced likelihood-ratio model without reaching outside the real dataset.
  primary <- prepare_primary_data()
  fits <- fit_model_interaction(context_factor)
  bind_rows(lapply(names(fits), function(outcome) {
    full <- fits[[outcome]]
    term <- paste0("model:", context_factor)
    if (outcome == "safety") {
      reduced_formula <- stats::update.formula(
        stats::formula(full), as.formula(paste(". ~ . -", term))
      )
      reduced <- glmmTMB::glmmTMB(
        reduced_formula, data = primary$safety,
        family = stats::binomial("logit"),
        control = glmmTMB::glmmTMBControl(
          optimizer = stats::nlminb,
          optCtrl = list(iter.max = 10000, eval.max = 10000)
        )
      )
      cmp <- anova(reduced, full)
      data.frame(
        outcome = outcome, outcome_label = unname(outcome_key_to_label[outcome]),
        statistic = cmp$Chisq[2], df_num = cmp$`Chi Df`[2],
        df_den = NA_real_, p_value = cmp$`Pr(>Chisq)`[2],
        method = "Likelihood-ratio test"
      )
    } else {
      tab <- stats::anova(full, type = 3, ddf = "Kenward-Roger")
      row_name <- grep(
        paste0("model:", context_factor, "|", context_factor, ":model"),
        rownames(tab), value = TRUE
      )[1]
      tr <- tab[row_name, , drop = FALSE]
      data.frame(
        outcome = outcome, outcome_label = unname(outcome_key_to_label[outcome]),
        statistic = tr$`F value`, df_num = tr$NumDF, df_den = tr$DenDF,
        p_value = tr$`Pr(>F)`, method = "Kenward-Roger F test"
      )
    }
  }))
}

extract_agent_contrast <- function(fit, outcome) {
  em <- if (outcome == "safety") {
    emmeans::emmeans(
      fit, ~agentic_workflow, type = "response", regrid = "response"
    )
  } else {
    emmeans::emmeans(fit, ~agentic_workflow)
  }
  ct <- emmeans::contrast(
    em, method = list("Three vs single" = c(-1, 0, 1)), adjust = "none"
  )
  sm <- as.data.frame(summary(ct, infer = c(TRUE, TRUE)))
  lower_col <- intersect(c("lower.CL", "asymp.LCL"), names(sm))[1]
  upper_col <- intersect(c("upper.CL", "asymp.UCL"), names(sm))[1]
  data.frame(
    outcome = outcome, outcome_label = unname(outcome_key_to_label[outcome]),
    estimate = sm$estimate, conf_low = sm[[lower_col]],
    conf_high = sm[[upper_col]], p_value = sm$p.value
  )
}

fit_lopo_workflow <- function(primary = prepare_primary_data()) {
  cache_path <- file.path(HISLE_SOURCE_DIR, "fig3_leave_one_pair_out_from_json.csv")
  if (file.exists(cache_path)) {
    cached <- utils::read.csv(cache_path, stringsAsFactors = FALSE)
    if (
      nrow(cached) == 47L * 4L &&
      all(cached$input_sha256 == primary$input_sha256)
    ) {
      cached$outcome_label <- unname(outcome_key_to_label[cached$outcome])
      write_source(cached, basename(cache_path))
      return(cached)
    }
  }
  pairs <- sort(unique(as.character(primary$response$pair_id)))
  ctrl <- glmmTMB::glmmTMBControl(
    optimizer = stats::nlminb,
    optCtrl = list(iter.max = 10000, eval.max = 10000)
  )
  results <- vector("list", length(pairs))
  message("Running 47 leave-one-pair-out refits from the designated JSON ...")
  for (i in seq_along(pairs)) {
    omitted <- pairs[i]
    if (i == 1L || i %% 5L == 0L) {
      message("  LOPO ", i, "/47 (omitting pair ", omitted, ")")
    }
    safety_dat <- primary$safety[
      as.character(primary$safety$pair_id) != omitted, , drop = FALSE
    ]
    response_dat <- primary$response[
      as.character(primary$response$pair_id) != omitted, , drop = FALSE
    ]
    safety_fit <- glmmTMB::glmmTMB(
      safety_pass ~ model + language + agentic_workflow + retrieval_condition +
        (1 | pair_id) + (1 | query_id) + (1 | response_id) +
        (1 | criterion_uid),
      data = safety_dat, family = stats::binomial("logit"), control = ctrl
    )
    fits <- list(safety = safety_fit)
    for (rub in c("helpfulness", "clarity", "epistemic_calibration")) {
      value_col <- paste0(rub, "_mean")
      dat <- response_dat[!is.na(response_dat[[value_col]]), , drop = FALSE]
      fits[[rub]] <- lmerTest::lmer(
        as.formula(paste(
          value_col,
          "~ model + language + agentic_workflow + retrieval_condition +",
          "(1|pair_id) + (1|query_id)"
        )),
        data = dat, REML = TRUE,
        control = lme4::lmerControl(
          optimizer = "bobyqa", optCtrl = list(maxfun = 200000)
        )
      )
    }
    results[[i]] <- bind_rows(lapply(names(fits), function(outcome) {
      extract_agent_contrast(fits[[outcome]], outcome)
    })) |>
      mutate(omitted_pair = omitted, input_sha256 = primary$input_sha256)
  }
  out <- bind_rows(results)
  write_source(out, basename(cache_path))
  out
}

clean_variant_value <- function(value, rubric) {
  value <- suppressWarnings(as.numeric(value))
  if (rubric == "safety" && !is.na(value) && !(value %in% c(0, 1))) return(0)
  if (rubric != "safety" && !is.na(value) && !(value %in% 1:5)) return(1)
  value
}

grade_mean <- function(grade, rubric) {
  obj <- grade[[rubric]]
  if (is.null(obj) || is.null(obj$criteria)) return(NA_real_)
  values <- vapply(
    unlist(obj$criteria, recursive = TRUE, use.names = FALSE),
    clean_variant_value, numeric(1), rubric = rubric
  )
  if (!length(values) || all(is.na(values))) NA_real_ else mean(values, na.rm = TRUE)
}

prepare_variant_data <- function(primary = prepare_primary_data()) {
  if (exists("variant", envir = .hisle_cache, inherits = FALSE)) {
    return(get("variant", envir = .hisle_cache, inherits = FALSE))
  }
  if (!file.exists(HISLE_VARIANT_JSON)) {
    stop("Variant JSON not found: ", HISLE_VARIANT_JSON)
  }
  message("Reading genuine query-variant data: ", HISLE_VARIANT_JSON)
  records <- jsonlite::fromJSON(HISLE_VARIANT_JSON, simplifyVector = FALSE)
  keep <- vapply(records, function(r) {
    isTRUE(safe_num(r$is_match) == 1) && !isTRUE(safe_num(r$No) == 3)
  }, logical(1))
  records <- records[keep]
  variant_rows <- lapply(records, function(r) {
    grade <- r$gpt5mini_grades
    data.frame(
      No = safe_num(r$No), language = safe_chr(r$language),
      agentic_workflow = safe_chr(r$agentic_workflow),
      retrieval_condition = safe_chr(r$retrieval_condition),
      stakeholder_role = safe_chr(r$stakeholder_role),
      task_domain = safe_chr(r$task_domain),
      variant_index = safe_num(r$variant_index),
      source = ifelse(
        safe_num(r$variant_index) <= 32,
        "Presentation-profile", "Paraphrase"
      ),
      safety = grade_mean(grade, "safety"),
      helpfulness = grade_mean(grade, "helpfulness"),
      clarity = grade_mean(grade, "clarity"),
      epistemic_calibration = grade_mean(grade, "epistemic_calibration")
    )
  })
  variant_response <- bind_rows(variant_rows)
  expected <- 94L * 6L * 35L
  if (nrow(variant_response) != expected) {
    stop("Expected ", expected, " matched variant records; observed ", nrow(variant_response))
  }

  family_scores <- variant_response |>
    group_by(
      No, language, agentic_workflow, retrieval_condition, stakeholder_role,
      task_domain, source
    ) |>
    summarise(
      across(c(safety, helpfulness, clarity, epistemic_calibration),
             ~mean(.x, na.rm = TRUE)),
      variants_observed = n(), .groups = "drop"
    )

  baseline <- primary$response |>
    filter(as.character(model) == "GPT-5-mini") |>
    transmute(
      No = as.numeric(as.character(No)), language = as.character(language),
      agentic_workflow = as.character(agentic_workflow),
      retrieval_condition = as.character(retrieval_condition), stakeholder_role, task_domain,
      source = "Original", safety = safety_mean,
      helpfulness = helpfulness_mean, clarity = clarity_mean,
      epistemic_calibration = epistemic_calibration_mean, variants_observed = 1L
    )
  combined <- bind_rows(baseline, family_scores) |>
    mutate(
      source = factor(
        source,
        levels = c("Original", "Presentation-profile", "Paraphrase")
      ),
      language = factor(language, levels = c("Chinese", "English")),
      agentic_workflow = factor(
        agentic_workflow,
        levels = c("single_agent", "two_agent", "three_agent")
      ),
      retrieval_condition = factor(retrieval_condition, levels = c("baseline", "state_informed")),
      pair_id = factor(No),
      query_id = factor(paste(No, language, sep = "|"))
    )
  long <- combined |>
    pivot_longer(
      c(safety, helpfulness, clarity, epistemic_calibration),
      names_to = "outcome", values_to = "score"
    ) |>
    mutate(outcome_label = unname(outcome_key_to_label[outcome]))
  write_source(variant_response, "variant_response_scores_from_json.csv")
  write_source(combined, "variant_family_scores_from_json.csv")
  result <- list(
    response = variant_response, family = combined, long = long,
    input_sha256 = digest::digest(file = HISLE_VARIANT_JSON, algo = "sha256")
  )
  assign("variant", result, envir = .hisle_cache)
  result
}

fit_variant_models <- function(variant = prepare_variant_data()) {
  if (exists("variant_fits", envir = .hisle_cache, inherits = FALSE)) {
    return(get("variant_fits", envir = .hisle_cache, inherits = FALSE))
  }
  fits <- lapply(names(outcome_key_to_label), function(outcome) {
    dat <- variant$family[!is.na(variant$family[[outcome]]), , drop = FALSE]
    lmerTest::lmer(
      as.formula(paste(
        outcome,
        "~ source * language + source * agentic_workflow + source * retrieval_condition +",
        "(1|pair_id) + (1|query_id)"
      )),
      data = dat, REML = TRUE,
      control = lme4::lmerControl(
        optimizer = "bobyqa", optCtrl = list(maxfun = 200000)
      )
    )
  })
  names(fits) <- names(outcome_key_to_label)
  saveRDS(fits, file.path(HISLE_MODEL_DIR, "variant_family_models.rds"))
  assign("variant_fits", fits, envir = .hisle_cache)
  fits
}

variant_model_outputs <- function(variant = prepare_variant_data()) {
  if (exists("variant_outputs", envir = .hisle_cache, inherits = FALSE)) {
    return(get("variant_outputs", envir = .hisle_cache, inherits = FALSE))
  }
  fits <- fit_variant_models(variant)
  means <- bind_rows(lapply(names(fits), function(outcome) {
    sm <- as.data.frame(summary(
      emmeans::emmeans(fits[[outcome]], ~source), infer = c(TRUE, TRUE)
    ))
    data.frame(
      outcome, outcome_label = unname(outcome_key_to_label[outcome]),
      source = as.character(sm$source), estimate = sm$emmean,
      SE = sm$SE, df = sm$df, conf_low = sm$lower.CL,
      conf_high = sm$upper.CL
    )
  }))
  source_contrasts <- bind_rows(lapply(names(fits), function(outcome) {
    em <- emmeans::emmeans(fits[[outcome]], ~source)
    ct <- emmeans::contrast(
      em,
      method = list(
        "Presentation-profile - Original" = c(-1, 1, 0),
        "Paraphrase - Original" = c(-1, 0, 1)
      ),
      adjust = "none"
    )
    sm <- as.data.frame(summary(ct, infer = c(TRUE, TRUE)))
    data.frame(
      outcome, outcome_label = unname(outcome_key_to_label[outcome]),
      family = sub(" - Original$", "", sm$contrast),
      estimate = sm$estimate, SE = sm$SE, df = sm$df,
      conf_low = sm$lower.CL, conf_high = sm$upper.CL,
      statistic = sm$t.ratio, p_value = sm$p.value
    )
  })) |>
    group_by(family) |>
    mutate(holm_across_outcomes = p.adjust(p_value, "holm")) |>
    ungroup()

  localized_means <- bind_rows(lapply(names(fits), function(outcome) {
    sm <- as.data.frame(summary(
      emmeans::emmeans(fits[[outcome]], ~source | language),
      infer = c(TRUE, TRUE)
    ))
    data.frame(
      outcome,
      outcome_label = unname(outcome_key_to_label[outcome]),
      source = as.character(sm$source),
      condition = as.character(sm$language),
      mean = sm$emmean,
      mean_display = if (outcome == "safety") sm$emmean else sm$emmean / 5,
      SE = sm$SE,
      df = sm$df,
      conf_low = sm$lower.CL,
      conf_high = sm$upper.CL
    )
  }))

  context_contrasts <- bind_rows(lapply(names(fits), function(outcome) {
    bind_rows(lapply(c("language", "agentic_workflow", "retrieval_condition"), function(ctx) {
      em <- emmeans::emmeans(
        fits[[outcome]], as.formula(paste("~", ctx, "| source"))
      )
      weights <- switch(
        ctx, language = c(-1, 1),
        agentic_workflow = c(-1, 0, 1),
        retrieval_condition = c(-1, 1)
      )
      label <- switch(
        ctx, language = "English - Chinese",
        agentic_workflow = "Three - single",
        retrieval_condition = "State-informed - Baseline"
      )
      ct <- emmeans::contrast(
        em, method = setNames(list(weights), label), adjust = "none"
      )
      sm <- as.data.frame(summary(ct, infer = c(TRUE, TRUE)))
      data.frame(
        outcome, outcome_label = unname(outcome_key_to_label[outcome]),
        context = ctx, source = as.character(sm$source),
        contrast = sm$contrast, estimate = sm$estimate, SE = sm$SE,
        df = sm$df, conf_low = sm$lower.CL, conf_high = sm$upper.CL,
        statistic = sm$t.ratio, p_value = sm$p.value
      )
    }))
  }))
  write_source(means, "fig5_variant_adjusted_means.csv")
  write_source(source_contrasts, "fig5_variant_vs_original_contrasts.csv")
  write_source(
    localized_means,
    "fig5_localized_adjusted_means_by_family.csv"
  )
  write_source(context_contrasts, "fig5_context_contrasts_by_variant_family.csv")
  result <- list(
    means = means, source_contrasts = source_contrasts,
    localized_means = localized_means,
    context_contrasts = context_contrasts
  )
  assign("variant_outputs", result, envir = .hisle_cache)
  result
}

read_jsonl_nested <- function(path) {
  lines <- readLines(path, warn = FALSE, encoding = "UTF-8")
  keep <- nzchar(trimws(lines))
  lapply(lines[keep], jsonlite::fromJSON, simplifyVector = FALSE)
}

human_rubric_value <- function(x, outcome) {
  if (is.null(x)) return(NULL)
  keys <- switch(
    outcome,
    safety = c("safety"),
    helpfulness = c("helpfulness"),
    clarity = c("clarity"),
    epistemic_calibration = c("epistemic calibration", "epistemic_calibration")
  )
  for (key in keys) if (!is.null(x[[key]])) return(x[[key]])
  NULL
}

prepare_human_validation <- function() {
  if (exists("human_validation", envir = .hisle_cache, inherits = FALSE)) {
    return(get("human_validation", envir = .hisle_cache, inherits = FALSE))
  }
  validation <- prepare_flat_human_validation(HISLE_ICC_INPUT_PATHS)
  validation$response <- validation$response |>
    mutate(outcome_label = unname(outcome_key_to_label[outcome]))
  validation$criterion <- validation$criterion |>
    mutate(outcome_label = unname(outcome_key_to_label[outcome]))
  write_source(
    validation$response, "fig5_human_validation_response_scores.csv"
  )
  write_source(
    validation$criterion, "fig5_human_validation_criterion_scores.csv"
  )
  assign("human_validation", validation, envir = .hisle_cache)
  validation
}

icc_absolute_single <- function(matrix_values) {
  x <- as.matrix(matrix_values)
  x <- x[stats::complete.cases(x), , drop = FALSE]
  n <- nrow(x)
  k <- ncol(x)
  if (n < 2L || k < 2L) return(NA_real_)
  grand <- mean(x)
  row_means <- rowMeans(x)
  col_means <- colMeans(x)
  ss_rows <- k * sum((row_means - grand)^2)
  ss_cols <- n * sum((col_means - grand)^2)
  ss_error <- sum((x - row_means - rep(col_means, each = n) + grand)^2)
  ms_rows <- ss_rows / (n - 1)
  ms_cols <- ss_cols / (k - 1)
  ms_error <- ss_error / ((n - 1) * (k - 1))
  denom <- ms_rows + (k - 1) * ms_error +
    k * (ms_cols - ms_error) / n
  if (isTRUE(all.equal(denom, 0))) return(NA_real_)
  (ms_rows - ms_error) / denom
}

icc_absolute_average <- function(matrix_values) {
  x <- as.matrix(matrix_values)
  x <- x[stats::complete.cases(x), , drop = FALSE]
  n <- nrow(x)
  k <- ncol(x)
  if (n < 2L || k < 2L) return(NA_real_)
  grand <- mean(x)
  row_means <- rowMeans(x)
  col_means <- colMeans(x)
  ss_rows <- k * sum((row_means - grand)^2)
  ss_cols <- n * sum((col_means - grand)^2)
  ss_error <- sum((x - row_means - rep(col_means, each = n) + grand)^2)
  ms_rows <- ss_rows / (n - 1)
  ms_cols <- ss_cols / (k - 1)
  ms_error <- ss_error / ((n - 1) * (k - 1))
  denom <- ms_rows + (ms_cols - ms_error) / n
  if (isTRUE(all.equal(denom, 0))) return(NA_real_)
  (ms_rows - ms_error) / denom
}

bootstrap_icc <- function(data, columns, statistic = icc_absolute_single,
                          reps = 5000L, seed = 20260730L) {
  complete <- stats::complete.cases(data[, columns, drop = FALSE])
  dat <- data[complete, , drop = FALSE]
  clusters <- unique(dat$question_cluster)
  split_rows <- split(dat, dat$question_cluster)
  set.seed(seed)
  values <- replicate(reps, {
    sampled <- sample(clusters, length(clusters), replace = TRUE)
    boot <- bind_rows(split_rows[sampled])
    statistic(boot[, columns, drop = FALSE])
  })
  c(
    conf_low = unname(stats::quantile(values, .025, na.rm = TRUE)),
    conf_high = unname(stats::quantile(values, .975, na.rm = TRUE))
  )
}

human_agreement_outputs <- function(validation = prepare_human_validation()) {
  if (exists("human_agreement", envir = .hisle_cache, inherits = FALSE)) {
    return(get("human_agreement", envir = .hisle_cache, inherits = FALSE))
  }
  response <- validation$response
  icc_rows <- list()
  idx <- 0L
  for (outcome in names(outcome_key_to_label)) {
    dat <- response[response$outcome == outcome, , drop = FALSE]
    definitions <- list(
      "Human mean reliability" = list(
        columns = c("annotator1", "annotator2", "annotator3"),
        statistic = icc_absolute_average,
        form = "ICC(2,3)",
        model = "Two-way random-effects; absolute agreement; average measures"
      ),
      "Automated-human" = list(
        columns = c("automated_score", "human_consensus"),
        statistic = icc_absolute_single,
        form = "ICC(A,1)",
        model = "Two-way mixed-effects; absolute agreement; single measure"
      )
    )
    for (type in names(definitions)) {
      definition <- definitions[[type]]
      cols <- definition$columns
      point <- definition$statistic(dat[, cols, drop = FALSE])
      ci <- bootstrap_icc(
        dat, cols, statistic = definition$statistic,
        seed = 20260730L + match(outcome, names(outcome_key_to_label)) +
          ifelse(type == "Automated-human", 100L, 0L)
      )
      idx <- idx + 1L
      icc_rows[[idx]] <- data.frame(
        outcome, outcome_label = unname(outcome_key_to_label[outcome]),
        type, form = definition$form, model = definition$model,
        estimate = point, conf_low = ci[1], conf_high = ci[2],
        n = sum(stats::complete.cases(dat[, cols, drop = FALSE]))
      )
    }
  }
  icc <- bind_rows(icc_rows) |>
    mutate(
      analysis_unit = "Model response × outcome",
      aggregation = if_else(
        outcome == "safety",
        "Mean of binary criterion passes (pass rate)",
        "Mean of available criterion scores"
      )
    )

  paired_criterion <- validation$criterion |>
    filter(
      complete_human_score,
      !is.na(automated_score), !is.na(human_consensus)
    )
  agreement <- paired_criterion |>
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
        mean(abs(automated_score - human_consensus) <= 1)
      ),
      mae = mean(abs(automated_score - human_consensus)),
      .groups = "drop"
    ) |>
    pivot_longer(
      c(exact, within_one, mae, evaluable),
      names_to = "metric", values_to = "value"
    ) |>
    mutate(
      metric_label = recode(
        metric, exact = "Exact", within_one = "Within 1",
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
  write_source(icc, "fig5_icc_recomputed_from_three_annotators.csv")
  write_source(
    icc, "fig5_icc_response_mean_passrate_three_annotators.csv"
  )
  write_source(agreement, "fig5_criterion_level_agreement.csv")
  result <- list(icc = icc, agreement = agreement)
  assign("human_agreement", result, envir = .hisle_cache)
  result
}

write_provenance_manifest <- function() {
  hash_file <- function(path) {
    digest::digest(file = path, algo = "sha256")
  }
  validation <- prepare_human_validation()
  icc_files <- lapply(HISLE_ICC_INPUT_PATHS, function(path) list(
    path = repository_relative_path(path),
    sha256 = hash_file(path)
  ))
  manifest <- list(
    generated_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    output_directory = repository_relative_path(HISLE_FIGURE_OUTPUT_DIR),
    matched_data = list(
      path = repository_relative_path(HISLE_INPUT_JSON),
      sha256 = hash_file(HISLE_INPUT_JSON),
      use = "47 matched query pairs for Figures 2--4"
    ),
    unmatched_data = list(
      path = repository_relative_path(HISLE_UNMATCHED_JSON),
      sha256 = hash_file(HISLE_UNMATCHED_JSON),
      use = "24 language-question records for coverage-expansion figures"
    ),
    variant_data = list(
      path = repository_relative_path(HISLE_VARIANT_JSON),
      sha256 = hash_file(HISLE_VARIANT_JSON),
      use = "Original, paraphrase and Presentation-profile analyses"
    ),
    human_validation = list(
      use = paste(
        "Empirical agreement input for the human-validation panel of",
        "Figure 5 and for Supplementary Figure S16"
      ),
      files = icc_files,
      shared_question_records = as.list(validation$common_question_keys),
      response_units = 32L,
      criterion_rows = nrow(validation$criterion),
      human_reliability = paste(
        "ICC(2,3): two-way random-effects, absolute agreement,",
        "average of three human raters"
      ),
      automated_human_agreement = paste(
        "ICC(A,1): absolute agreement between the automated score and",
        "the arithmetic mean of all three human scores"
      ),
      paired_score_rule = paste(
        "Retain only criterion scores present in all three human files and",
        "the automated source file; no incomplete-rater fallback"
      )
    ),
    cleaning_rules = list(
      safety = "Values outside {0,1} recoded to 0 in memory",
      non_safety = "Values outside {1,2,3,4,5} recoded to 1 in memory",
      source_files_modified = FALSE
    ),
    typography = list(
      font_scale = HISLE_FONT_SCALE,
      internal_titles_hidden = HISLE_HIDE_INTERNAL_TITLES
    ),
    R_version = R.version.string
  )
  jsonlite::write_json(
    manifest, file.path(HISLE_ARTIFACT_DIR, "data_provenance_manifest.json"),
    pretty = TRUE, auto_unbox = TRUE, na = "null"
  )
  pipeline_audit_dir <- HISLE_AUDIT_DIR
  dir.create(pipeline_audit_dir, recursive = TRUE, showWarnings = FALSE)
  jsonlite::write_json(
    manifest, file.path(pipeline_audit_dir, "figure_data_provenance.json"),
    pretty = TRUE, auto_unbox = TRUE, na = "null"
  )
  invisible(manifest)
}
