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

analysis_version <- "s14_lopo_v1"
artifact_dir <- file.path(data_visualize_dir, "artifacts", "supplementary")
source_dir <- file.path(artifact_dir, "source_data")
figure_dir <- Sys.getenv(
  "HISLE_SUPP_FIGURE_OUTPUT_DIR",
  unset = file.path(artifact_dir, "figures")
)
model_dir <- file.path(artifact_dir, "models", "s14_leave_one_pair_out")
invisible(lapply(
  c(artifact_dir, source_dir, figure_dir, model_dir),
  dir.create, recursive = TRUE, showWarnings = FALSE
))

outcome_labels_s14 <- c(
  safety = "Safety",
  helpfulness = "Helpfulness",
  clarity = "Clarity",
  epistemic_calibration = "Epistemic calibration"
)
contrast_specs <- list(
  workflow = list(
    factor = "agentic_workflow",
    label = "Three-agent vs single-agent",
    weights = c(-1, 0, 1)
  ),
  localized_condition = list(
    factor = "language",
    label = "English vs Chinese",
    weights = c(-1, 1)
  )
)

primary <- prepare_primary_data()
stopifnot(
  identical(levels(primary$response$language), c("Chinese", "English")),
  identical(
    levels(primary$response$agentic_workflow),
    c("single_agent", "two_agent", "three_agent")
  )
)
pairs <- as.character(sort(unique(as.numeric(as.character(primary$response$pair_id)))))
if (length(pairs) != 47L) stop("Expected 47 matched pairs; found ", length(pairs))

pair_mapping <- data.frame(
  pair_id = pairs,
  omitted_pair_display = seq_along(pairs)
)
utils::write.csv(
  pair_mapping, file.path(source_dir, "s14_pair_id_mapping.csv"),
  row.names = FALSE, na = ""
)

fit_subset_models <- function(safety_dat, response_dat) {
  fit_warnings <- character()
  fits <- withCallingHandlers({
    ctrl <- glmmTMB::glmmTMBControl(
      optimizer = stats::nlminb,
      optCtrl = list(iter.max = 10000, eval.max = 10000)
    )
    out <- list(
      safety = glmmTMB::glmmTMB(
        safety_pass ~ model + language + agentic_workflow + retrieval_condition +
          (1 | pair_id) + (1 | query_id) + (1 | response_id) +
          (1 | criterion_uid),
        data = safety_dat, family = stats::binomial("logit"), control = ctrl
      )
    )
    for (outcome in c("helpfulness", "clarity", "epistemic_calibration")) {
      value_col <- paste0(outcome, "_mean")
      dat <- response_dat[!is.na(response_dat[[value_col]]), , drop = FALSE]
      out[[outcome]] <- lmerTest::lmer(
        stats::as.formula(paste(
          value_col,
          "~ model + language + agentic_workflow + retrieval_condition +",
          "(1 | pair_id) + (1 | query_id)"
        )),
        data = dat, REML = TRUE,
        control = lme4::lmerControl(
          optimizer = "bobyqa", optCtrl = list(maxfun = 200000)
        )
      )
    }
    out
  }, warning = function(w) {
    fit_warnings <<- unique(c(fit_warnings, conditionMessage(w)))
    invokeRestart("muffleWarning")
  })
  list(fits = fits, warnings = fit_warnings)
}

model_status <- function(fits, analysis_set, omitted_pair, warnings) {
  bind_rows(lapply(names(fits), function(outcome) {
    fit <- fits[[outcome]]
    if (outcome == "safety") {
      converged <- isTRUE(fit$fit$convergence == 0L) && isTRUE(fit$sdr$pdHess)
      singular <- NA
    } else {
      conv_messages <- fit@optinfo$conv$lme4$messages
      converged <- is.null(conv_messages)
      singular <- lme4::isSingular(fit, tol = 1e-4)
    }
    data.frame(
      analysis_set = analysis_set,
      omitted_pair = omitted_pair,
      outcome = outcome,
      converged = converged,
      singular = singular,
      warnings = paste(warnings, collapse = " | ")
    )
  }))
}

extract_contrasts <- function(fits, analysis_set, omitted_pair) {
  bind_rows(lapply(names(fits), function(outcome) {
    fit <- fits[[outcome]]
    bind_rows(lapply(names(contrast_specs), function(contrast_id) {
      spec <- contrast_specs[[contrast_id]]
      em_formula <- stats::as.formula(paste("~", spec$factor))
      em <- if (outcome == "safety") {
        emmeans::emmeans(
          fit, em_formula, type = "response", regrid = "response"
        )
      } else {
        emmeans::emmeans(fit, em_formula)
      }
      ct <- emmeans::contrast(
        em,
        method = stats::setNames(list(spec$weights), spec$label),
        adjust = "none"
      )
      sm <- as.data.frame(summary(ct, infer = c(TRUE, TRUE)))
      lower_col <- intersect(c("lower.CL", "asymp.LCL"), names(sm))[1]
      upper_col <- intersect(c("upper.CL", "asymp.UCL"), names(sm))[1]
      statistic_col <- intersect(c("t.ratio", "z.ratio"), names(sm))[1]
      data.frame(
        analysis_version = analysis_version,
        analysis_set = analysis_set,
        omitted_pair = omitted_pair,
        outcome = outcome,
        outcome_label = unname(outcome_labels_s14[outcome]),
        contrast_id = contrast_id,
        contrast_label = spec$label,
        estimate = sm$estimate,
        SE = sm$SE,
        df = if ("df" %in% names(sm)) sm$df else NA_real_,
        conf_low = sm[[lower_col]],
        conf_high = sm[[upper_col]],
        statistic = sm[[statistic_col]],
        p_value = sm$p.value,
        scale = if (outcome == "safety") {
          "Response-scale probability difference"
        } else {
          "Difference on the 1-5 outcome scale"
        },
        input_sha256 = primary$input_sha256
      )
    }))
  }))
}

cache_path <- file.path(source_dir, "s14_leave_one_pair_out_estimates.csv")
status_path <- file.path(source_dir, "s14_model_status.csv")
cache_ok <- FALSE
if (file.exists(cache_path)) {
  cached <- utils::read.csv(cache_path, stringsAsFactors = FALSE)
  cache_ok <- nrow(cached) == 47L * 4L * 2L &&
    all(cached$analysis_version == analysis_version) &&
    all(cached$input_sha256 == primary$input_sha256) &&
    setequal(cached$omitted_pair, pairs) &&
    setequal(cached$contrast_id, names(contrast_specs))
}

if (cache_ok) {
  lopo <- cached
  message("Using the completed S14 leave-one-pair-out result set.")
} else {
  lopo_rows <- vector("list", length(pairs))
  status_rows <- vector("list", length(pairs))
  message("Running S14 leave-one-pair-out refits for 47 matched pairs ...")
  for (i in seq_along(pairs)) {
    omitted <- pairs[i]
    message("  S14 refit ", i, "/", length(pairs), ": omit pair ", omitted)
    fitted <- fit_subset_models(
      primary$safety[as.character(primary$safety$pair_id) != omitted, , drop = FALSE],
      primary$response[as.character(primary$response$pair_id) != omitted, , drop = FALSE]
    )
    lopo_rows[[i]] <- extract_contrasts(
      fitted$fits, "Leave one pair out", omitted
    )
    status_rows[[i]] <- model_status(
      fitted$fits, "Leave one pair out", omitted, fitted$warnings
    )
  }
  lopo <- bind_rows(lopo_rows)
  status <- bind_rows(status_rows)
  utils::write.csv(lopo, cache_path, row.names = FALSE, na = "")
  utils::write.csv(status, status_path, row.names = FALSE, na = "")
}

message("Fitting the full-data reference models for S14 ...")
full_fit <- fit_subset_models(primary$safety, primary$response)
full <- extract_contrasts(full_fit$fits, "Full data", NA_character_)
full_status <- model_status(
  full_fit$fits, "Full data", NA_character_, full_fit$warnings
)
utils::write.csv(
  full, file.path(source_dir, "s14_full_data_estimates.csv"),
  row.names = FALSE, na = ""
)
utils::write.csv(
  full_status, file.path(source_dir, "s14_full_data_model_status.csv"),
  row.names = FALSE, na = ""
)

lopo <- lopo |>
  mutate(
    omitted_pair = as.character(omitted_pair),
    outcome_label = unname(outcome_labels_s14[outcome])
  ) |>
  left_join(pair_mapping, by = c("omitted_pair" = "pair_id")) |>
  mutate(
    outcome_label = factor(
      outcome_label, levels = unname(outcome_labels_s14)
    ),
    contrast_label = factor(
      contrast_label,
      levels = vapply(contrast_specs, `[[`, character(1), "label")
    )
  )
utils::write.csv(
  lopo |>
    select(-omitted_pair_display) |>
    mutate(
      outcome_label = as.character(outcome_label),
      contrast_label = as.character(contrast_label)
    ),
  cache_path, row.names = FALSE, na = ""
)
full <- full |>
  mutate(
    outcome_label = factor(
      outcome_label, levels = unname(outcome_labels_s14)
    ),
    contrast_label = factor(
      contrast_label,
      levels = vapply(contrast_specs, `[[`, character(1), "label")
    )
  )

p14 <- ggplot(
  lopo,
  aes(estimate, omitted_pair_display, colour = outcome_label)
) +
  geom_rect(
    data = full,
    aes(
      xmin = conf_low, xmax = conf_high, ymin = -Inf, ymax = Inf,
      fill = outcome_label
    ),
    inherit.aes = FALSE, alpha = 0.14, colour = NA
  ) +
  geom_vline(
    data = full, aes(xintercept = estimate, colour = outcome_label),
    linewidth = 0.65
  ) +
  geom_point(size = 1.15, alpha = 0.88) +
  facet_grid(contrast_label ~ outcome_label, scales = "free_x") +
  scale_colour_manual(values = outcome_cols, guide = "none") +
  scale_fill_manual(values = outcome_cols, guide = "none") +
  scale_y_reverse(
    breaks = c(1, seq(5, 45, by = 5), 47),
    expand = expansion(mult = c(0.02, 0.02))
  ) +
  labs(
    x = "Leave-one-pair-out estimate",
    y = "Omitted matched pair",
    caption = paste(
      "Points show estimates after omitting each matched pair.",
      "Vertical lines and shaded bands show the full-data estimate and 95% CI."
    )
  ) +
  theme_nature(base_size = 7) +
  theme(
    strip.text = element_text(size = 6.5),
    plot.caption = element_text(size = 6, colour = pal["mid"], hjust = 0)
  )

ggplot2::ggsave(
  file.path(figure_dir, "Supplementary_Figure_S14.pdf"),
  p14, width = 183, height = 175, units = "mm", device = grDevices::pdf,
  useDingbats = FALSE
)
ggplot2::ggsave(
  file.path(figure_dir, "Supplementary_Figure_S14.svg"),
  p14, width = 183, height = 175, units = "mm", device = svglite::svglite
)
ggplot2::ggsave(
  file.path(figure_dir, "Supplementary_Figure_S14.png"),
  p14, width = 183, height = 175, units = "mm", dpi = 300,
  device = ragg::agg_png, background = "white"
)
ggplot2::ggsave(
  file.path(figure_dir, "Supplementary_Figure_S14.tiff"),
  p14, width = 183, height = 175, units = "mm", dpi = 600,
  device = ragg::agg_tiff, compression = "lzw", background = "white"
)

manifest <- list(
  analysis_version = analysis_version,
  input_path = repository_relative_path(HISLE_INPUT_JSON),
  input_sha256 = primary$input_sha256,
  matched_pairs = length(pairs),
  leave_one_pair_out_refits = length(pairs),
  contrasts = list(
    workflow = "Three-agent minus single-agent",
    localized_condition = "English minus Chinese"
  ),
  safety_scale = "Response-scale probability difference",
  non_safety_scale = "Difference on the 1-5 outcome scale",
  safety_formula = paste(
    "safety_pass ~ model + language + agentic_workflow + retrieval_condition +",
    "(1|pair_id) + (1|query_id) + (1|response_id) + (1|criterion_uid)"
  ),
  non_safety_formula = paste(
    "outcome_mean ~ model + language + agentic_workflow + retrieval_condition +",
    "(1|pair_id) + (1|query_id)"
  )
)
jsonlite::write_json(
  manifest, file.path(artifact_dir, "s14_analysis_manifest.json"),
  pretty = TRUE, auto_unbox = TRUE
)

message("S14 analysis and figure files are in: ", artifact_dir)
