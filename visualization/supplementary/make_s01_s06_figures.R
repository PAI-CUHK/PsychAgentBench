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
model_dir <- file.path(artifact_dir, "models", "s01_s06")
invisible(lapply(c(figure_dir, source_dir, model_dir), dir.create,
                 recursive = TRUE, showWarnings = FALSE))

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

short_context_level <- function(x) {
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

primary <- prepare_primary_data()
input_sha <- primary$input_sha256

# S1: model-specific contrasts for the five prespecified context factors.
context_labels <- c(
  language = "Language", agentic_workflow = "Agentic workflow",
  retrieval_condition = "Iterative-search configuration", stakeholder_role = "Stakeholder role",
  task_domain = "Task domain"
)
context_order <- names(context_labels)

extract_model_pairwise <- function(context_factor) {
  fits <- fit_model_interaction(context_factor, primary)
  bind_rows(lapply(names(fits), function(outcome) {
    fit <- fits[[outcome]]
    specs <- stats::as.formula(paste("~", context_factor, "| model"))
    em <- if (outcome == "safety") {
      emmeans::emmeans(fit, specs, type = "response", regrid = "response")
    } else {
      emmeans::emmeans(fit, specs)
    }
    adjustment <- if (context_factor %in%
                      c("agentic_workflow", "stakeholder_role", "task_domain")) {
      "tukey"
    } else {
      "none"
    }
    sm <- as.data.frame(summary(emmeans::contrast(em, method = "pairwise",
                                                   adjust = adjustment),
                                infer = c(TRUE, TRUE)))
    lower_col <- intersect(c("lower.CL", "asymp.LCL"), names(sm))[1]
    upper_col <- intersect(c("upper.CL", "asymp.UCL"), names(sm))[1]
    data.frame(
      outcome = outcome,
      outcome_label = unname(outcome_key_to_label[outcome]),
      context = context_factor,
      context_label = unname(context_labels[context_factor]),
      model = as.character(sm$model),
      contrast = as.character(sm$contrast), estimate = sm$estimate,
      SE = sm$SE, df = if ("df" %in% names(sm)) sm$df else NA_real_,
      conf_low = sm[[lower_col]], conf_high = sm[[upper_col]],
      p_value = sm$p.value, adjustment = adjustment,
      input_sha256 = input_sha
    )
  }))
}

s1_contrasts <- bind_rows(lapply(context_order, extract_model_pairwise)) |>
  mutate(
    contrast_display = vapply(strsplit(contrast, " - ", fixed = TRUE),
                              function(z) paste(short_context_level(z), collapse = " − "),
                              character(1)),
    context = factor(context, levels = context_order),
    row_label = paste(context_label, contrast_display, sep = ": "),
    nominal = p_value < 0.05,
    outcome_label = factor(outcome_label, levels = outcome_levels)
  )
s1_omnibus <- bind_rows(lapply(context_order, function(ctx) {
  interaction_omnibus(ctx) |> mutate(context = ctx)
})) |>
  mutate(context_label = unname(context_labels[context]))
write_supp_source(s1_contrasts, "s01_model_specific_context_contrasts.csv")
write_supp_source(s1_omnibus, "s01_model_by_context_interaction_tests.csv")

row_levels <- s1_contrasts |>
  distinct(context, row_label) |>
  arrange(context, row_label) |>
  pull(row_label)
s1_contrasts$row_label <- factor(s1_contrasts$row_label, levels = rev(row_levels))
s1_interaction_labels <- s1_contrasts |>
  distinct(outcome, outcome_label, context, context_label, row_label) |>
  group_by(outcome, outcome_label, context, context_label) |>
  slice_min(as.numeric(row_label), n = 1, with_ties = FALSE) |>
  ungroup() |>
  left_join(s1_omnibus |> select(outcome, context, p_value),
            by = c("outcome", "context")) |>
  mutate(label = if_else(p_value < 0.001, "interaction P<0.001",
                         sprintf("interaction P=%.3f", p_value)))

p_s1 <- ggplot(s1_contrasts,
               aes(estimate, row_label, colour = model, group = model)) +
  geom_vline(xintercept = 0, linetype = 2, colour = pal["mid"], linewidth = 0.35) +
  geom_errorbar(aes(xmin = conf_low, xmax = conf_high), orientation = "y",
                width = 0, linewidth = 0.42,
                position = position_dodge(width = 0.62)) +
  geom_point(aes(fill = if_else(nominal, model, "Not nominal")), shape = 21,
             stroke = 0.45, size = 1.65,
             position = position_dodge(width = 0.62)) +
  geom_text(data = s1_interaction_labels,
            aes(x = Inf, y = row_label, label = label), inherit.aes = FALSE,
            hjust = 1.02, vjust = -0.9, size = 1.55, colour = pal["mid"]) +
  facet_wrap(~outcome_label, ncol = 2, scales = "free_x") +
  scale_colour_manual(values = model_cols) +
  scale_fill_manual(values = c(model_cols, "Not nominal" = "white"), guide = "none") +
  scale_x_continuous(expand = expansion(mult = c(0.14, 0.30))) +
  labs(x = "Adjusted contrast (first level minus second level)", y = NULL,
       colour = "Model") +
  theme_nature(base_size = 6.2) +
  theme(axis.text.y = element_text(size = 4.9), strip.text = element_text(size = 6.4),
        legend.position = "bottom")
save_supp_bundle(p_s1, 1, 235)

# S2: the 47 matched scenario pairs, counted once per pair.
s2_pairs <- primary$response |>
  transmute(pair_id = as.character(pair_id), stakeholder_role = as.character(stakeholder_role),
            task_domain = as.character(task_domain),
            psychiatric_category = as.character(psychiatric_category)) |>
  distinct() |>
  mutate(
    stakeholder_role = short_context_level(stakeholder_role),
    task_domain = short_context_level(task_domain),
    psychiatric_category =
      canonical_psychiatric_category_label(psychiatric_category)
  )
if (n_distinct(s2_pairs$pair_id) != 47L || nrow(s2_pairs) != 47L) {
  stop("S2 expected one metadata row for each of 47 matched pairs.")
}
s2_icd_counts <- s2_pairs |>
  count(level = psychiatric_category, name = "pairs") |>
  mutate(panel = "ICD-11-informed psychiatric category")
s2_counts <- bind_rows(
  s2_pairs |> count(level = stakeholder_role, name = "pairs") |>
    mutate(panel = "Stakeholder role"),
  s2_pairs |> count(level = task_domain, name = "pairs") |>
    mutate(panel = "Task domain"),
  s2_icd_counts
)
if (sum(s2_icd_counts$pairs) != 47L || nrow(s2_icd_counts) != 8L) {
  stop("S2 expected 47 pairs distributed across eight psychiatric categories.")
}
write_supp_source(s2_counts, "s02_matched_pair_composition.csv")

composition_panel <- function(data, title, fill_colour, base_size = 7.5) {
  if (HISLE_HIDE_INTERNAL_TITLES) title <- substr(title, 1, 1)
  ggplot(data, aes(pairs, reorder(level, pairs))) +
    geom_col(width = 0.7, fill = fill_colour) +
    geom_text(aes(label = pairs), hjust = -0.25, size = 2.5) +
    scale_x_continuous(expand = expansion(mult = c(0, 0.15)),
                       breaks = scales::pretty_breaks()) +
    labs(title = title, x = "Matched scenario pairs", y = NULL) +
    theme_nature(base_size = base_size) +
    theme(plot.title = element_text(face = "bold", hjust = 0, size = base_size + 0.4),
          plot.margin = margin(5.5, 8, 5.5, 5.5))
}

p_s2_stakeholder <- composition_panel(
  filter(s2_counts, panel == "Stakeholder role"),
  "a  Stakeholder role", pal["blue"]
)
p_s2_task <- composition_panel(
  filter(s2_counts, panel == "Task domain"),
  "b  Task domain", pal["teal"]
)
p_s2_icd <- composition_panel(
  s2_icd_counts, "c  ICD-11-informed psychiatric category",
  pal["violet"], base_size = 7.3
)
p_s2 <- cowplot::plot_grid(
  cowplot::plot_grid(p_s2_stakeholder, p_s2_task, nrow = 1, rel_widths = c(1, 1.05)),
  p_s2_icd, ncol = 1, rel_heights = c(1, 1.45)
)
save_supp_bundle(p_s2, 2, 155)

# S3–S6: current query-variant data, with the primary GPT-5-mini responses as
# the original-query reference.
variant <- prepare_variant_data(primary)
primary_meta <- primary$response |>
  transmute(No = as.numeric(as.character(No)), language = as.character(language),
            psychiatric_category = as.character(psychiatric_category)) |>
  distinct()
variant_family <- variant$family |>
  mutate(language = as.character(language)) |>
  left_join(primary_meta, by = c("No", "language")) |>
  mutate(
    source = factor(as.character(source), levels = names(variant_cols)),
    language = factor(language, levels = c("Chinese", "English")),
    agentic_workflow = factor(as.character(agentic_workflow),
                             levels = c("single_agent", "two_agent", "three_agent")),
    retrieval_condition = factor(as.character(retrieval_condition), levels = c("baseline", "state_informed")),
    stakeholder_role = factor(
      canonical_stakeholder_label(as.character(stakeholder_role))
    ),
    task_domain = factor(
      canonical_task_label(as.character(task_domain))
    ),
    psychiatric_category = factor(
      canonical_psychiatric_category_label(psychiatric_category)
    ),
    pair_id = factor(No), query_id = factor(paste(No, language, sep = "|"))
  )

variant_long <- variant_family |>
  pivot_longer(c(safety, helpfulness, clarity, epistemic_calibration),
               names_to = "outcome", values_to = "score") |>
  mutate(
    outcome_label = unname(outcome_key_to_label[outcome]),
    display_score = if_else(outcome == "safety", score, (score - 1) / 4)
  )

cluster_boot_source <- function(data, reps = 5000L, seed = 20260808L) {
  dat <- data |>
    group_by(query_id, source) |>
    summarise(value = mean(display_score, na.rm = TRUE), .groups = "drop") |>
    filter(is.finite(value))
  queries <- unique(dat$query_id)
  split_dat <- split(dat, dat$query_id)
  observed <- dat |> group_by(source) |>
    summarise(estimate = mean(value, na.rm = TRUE), .groups = "drop") |>
    mutate(estimate = estimate - mean(estimate))
  set.seed(seed)
  boot <- replicate(reps, {
    sampled <- sample(queries, length(queries), replace = TRUE)
    b <- bind_rows(split_dat[sampled]) |> group_by(source) |>
      summarise(value = mean(value, na.rm = TRUE), .groups = "drop") |>
      arrange(source)
    b$value - mean(b$value)
  })
  observed |>
    arrange(source) |>
    mutate(conf_low = apply(boot, 1, stats::quantile, probs = 0.025, na.rm = TRUE),
           conf_high = apply(boot, 1, stats::quantile, probs = 0.975, na.rm = TRUE),
           query_clusters = length(queries), bootstrap_reps = reps)
}

s3_data <- bind_rows(lapply(seq_along(names(outcome_key_to_label)), function(i) {
  outcome_name <- names(outcome_key_to_label)[i]
  cluster_boot_source(
    variant_long |> filter(.data$outcome == .env$outcome_name),
                      seed = 20260808L + i) |>
    mutate(outcome = outcome_name,
           outcome_label = unname(outcome_key_to_label[outcome_name]))
})) |>
  mutate(outcome_label = factor(outcome_label, levels = outcome_levels))
write_supp_source(s3_data, "s03_variant_overall_cluster_bootstrap.csv")
s3_source_offsets <- c(
  "Original" = -0.15, "Presentation-profile" = 0,
  "Paraphrase" = 0.15
)
s3_plot_data <- s3_data |>
  mutate(
    source = factor(
      source,
      levels = c("Original", "Presentation-profile", "Paraphrase")
    ),
    outcome_index = as.numeric(outcome_label),
    x_position = outcome_index + unname(s3_source_offsets[as.character(source)])
  )
p_s3 <- ggplot(
  s3_plot_data,
  aes(x_position, estimate, colour = source, shape = source, group = source)
) +
  geom_hline(yintercept = 0, linetype = 2, colour = pal["mid"]) +
  geom_line(linewidth = 0.55, alpha = 0.82) +
  geom_errorbar(
    aes(ymin = conf_low, ymax = conf_high),
    width = 0.07, linewidth = 0.5
  ) +
  geom_point(size = 2.1) +
  scale_colour_manual(values = variant_cols, labels = c(
    "Original" = "Original", "Presentation-profile" = "Presentation-profile",
    "Paraphrase" = "Paraphrase"
  )) +
  scale_shape_discrete(labels = c(
    "Original" = "Original", "Presentation-profile" = "Presentation-profile",
    "Paraphrase" = "Paraphrase"
  )) +
  scale_x_continuous(
    breaks = seq_along(outcome_levels), labels = outcome_levels,
    expand = expansion(add = 0.35)
  ) +
  labs(x = NULL, y = "Deviation from pooled outcome mean (normalized scale)",
       colour = "Query set", shape = "Query set") +
  theme_nature(base_size = 7.4) +
  theme(
    axis.text.x = element_text(angle = 22, hjust = 1),
    legend.position = "bottom"
  )
save_supp_bundle(p_s3, 3, 116)

fit_variant_display_model <- function(outcome, source_name) {
  dat <- variant_family |>
    filter(as.character(source) == source_name) |>
    droplevels() |>
    mutate(value = if (outcome == "safety") .data[[outcome]]
                   else (.data[[outcome]] - 1) / 4) |>
    filter(is.finite(value))
  fit <- lmerTest::lmer(
    value ~ language + agentic_workflow + retrieval_condition + stakeholder_role +
      task_domain + psychiatric_category +
      (1 | pair_id) + (1 | query_id),
    data = dat, REML = TRUE,
    control = lme4::lmerControl(optimizer = "bobyqa",
                                optCtrl = list(maxfun = 300000))
  )
  saveRDS(fit, file.path(
    model_dir,
    paste0("variant_display_", gsub("[^a-z]+", "_", tolower(source_name)),
           "_", outcome, ".rds")
  ))
  fit
}
variant_fits <- stats::setNames(lapply(names(variant_cols), function(source_name) {
  stats::setNames(lapply(names(outcome_key_to_label), function(outcome) {
    fit_variant_display_model(outcome, source_name)
  }), names(outcome_key_to_label))
}), names(variant_cols))

extract_adjusted_deviations <- function(fit, outcome, context, source_name) {
  em <- emmeans::emmeans(fit, stats::as.formula(paste("~", context)),
                         weights = "proportional")
  levels_ctx <- levels(droplevels(variant_family[
    as.character(variant_family$source) == source_name, , drop = FALSE
  ])[[context]])
  methods <- lapply(seq_along(levels_ctx), function(i) {
    w <- rep(-1 / length(levels_ctx), length(levels_ctx)); w[i] <- w[i] + 1
    w
  })
  names(methods) <- levels_ctx
  sm <- as.data.frame(summary(emmeans::contrast(em, method = methods, adjust = "none"),
                              infer = c(TRUE, TRUE)))
  data.frame(
    outcome = outcome, outcome_label = unname(outcome_key_to_label[outcome]),
    context = context, source = source_name,
    level = as.character(sm$contrast), estimate = sm$estimate, SE = sm$SE,
    df = sm$df, conf_low = sm$lower.CL, conf_high = sm$upper.CL
  )
}

extract_adjusted_means <- function(fit, outcome, context, source_name) {
  sm <- as.data.frame(summary(
    emmeans::emmeans(fit, stats::as.formula(paste("~", context)),
                     weights = "proportional"), infer = c(TRUE, TRUE)
  ))
  data.frame(
    outcome = outcome, outcome_label = unname(outcome_key_to_label[outcome]),
    context = context, source = source_name,
    level = as.character(sm[[context]]), estimate = sm$emmean, SE = sm$SE,
    df = sm$df, conf_low = sm$lower.CL, conf_high = sm$upper.CL
  )
}

extract_context_set <- function(contexts, means = FALSE) {
  bind_rows(lapply(names(variant_fits), function(source_name) {
    bind_rows(lapply(names(variant_fits[[source_name]]), function(outcome) {
      bind_rows(lapply(contexts, function(context) {
        fit <- variant_fits[[source_name]][[outcome]]
        if (means) extract_adjusted_means(fit, outcome, context, source_name)
        else extract_adjusted_deviations(fit, outcome, context, source_name)
      }))
    }))
  })) |>
    mutate(level_display = short_context_level(level),
           outcome_label = factor(outcome_label, levels = outcome_levels),
           context_label = dplyr::recode(context,
             language = "Language", agentic_workflow = "Agentic workflow",
             retrieval_condition = "Iterative-search configuration", stakeholder_role = "Stakeholder role",
             task_domain = "Task domain",
             psychiatric_category = "ICD-11-informed category"))
}

s4_data <- extract_context_set(c("language", "agentic_workflow", "retrieval_condition"))
s4_context_short <- c(
  "Language" = "Language",
  "Agentic workflow" = "Workflow",
  "Iterative-search configuration" = "Search configuration"
)
s4_panel_levels <- unlist(lapply(outcome_levels, function(o) {
  paste(o, unname(s4_context_short), sep = ": ")
}))
s4_data <- s4_data |>
  mutate(context_short = unname(s4_context_short[as.character(context_label)]),
         panel_label = factor(paste(outcome_label, context_short, sep = ": "),
                              levels = s4_panel_levels))
write_supp_source(s4_data, "s04_variant_system_context_adjusted_deviations.csv")
s4_fill_limit <- max(abs(s4_data$estimate), na.rm = TRUE)
s4_plot_data <- s4_data |>
  mutate(
    source = factor(
      source,
      levels = c("Original", "Presentation-profile", "Paraphrase")
    ),
    context_short = factor(
      context_short, levels = c("Language", "Workflow", "Search configuration")
    ),
    level_display = factor(
      level_display,
      levels = c(
        "Chinese", "English", "Single-agent", "Three-agent", "Two-agent",
        "State-informed", "Baseline"
      )
    ),
    ci_excludes_zero = conf_low > 0 | conf_high < 0,
    estimate_label = paste0(
      sprintf("%.3f", estimate), if_else(ci_excludes_zero, "*", "")
    ),
    text_tone = if_else(abs(estimate) >= 0.62 * s4_fill_limit, "light", "dark")
  )
p_s4 <- ggplot(s4_plot_data, aes(source, level_display, fill = estimate)) +
  geom_tile(colour = "white", linewidth = 0.62) +
  geom_text(
    aes(label = estimate_label, colour = text_tone),
    size = 1.7, fontface = "bold"
  ) +
  facet_grid(
    rows = vars(context_short), cols = vars(outcome_label),
    scales = "free_y", space = "free_y"
  ) +
  scale_x_discrete(labels = c(
    "Original" = "Original",
    "Presentation-profile" = "Presentation-\nprofile",
    "Paraphrase" = "Paraphrase"
  )) +
  scale_fill_gradient2(
    low = pal["coral"], mid = "#F7F7F7", high = pal["blue"], midpoint = 0,
    limits = c(-s4_fill_limit, s4_fill_limit), name = "Adjusted\ndeviation"
  ) +
  scale_colour_manual(
    values = c("dark" = pal["ink"], "light" = "white"), guide = "none"
  ) +
  labs(x = "Query set", y = NULL) +
  theme_nature(base_size = 6.2) +
  theme(
    axis.text.x = element_text(size = 4.8, angle = 30, hjust = 1),
    axis.text.y = element_text(size = 5.15),
    panel.grid = element_blank(), legend.position = "right"
  )
save_supp_bundle(p_s4, 4, 174)

s5_data <- extract_context_set(c("stakeholder_role", "task_domain"))
s5_panel_levels <- unlist(lapply(outcome_levels, function(o) {
  paste(o, c("Stakeholder role", "Task domain"), sep = " · ")
}))
s5_data <- s5_data |>
  mutate(panel_label = factor(paste(outcome_label, context_label, sep = " · "),
                              levels = s5_panel_levels))
write_supp_source(s5_data, "s05_variant_human_task_adjusted_deviations.csv")
s5_fill_limit <- max(abs(s5_data$estimate), na.rm = TRUE)
s5_plot_data <- s5_data |>
  mutate(
    source = factor(
      source,
      levels = c("Original", "Presentation-profile", "Paraphrase")
    ),
    context_label = factor(
      context_label, levels = c("Stakeholder role", "Task domain")
    ),
    level_display = factor(
      level_display,
      levels = c(
        "Caregiver", "Patient", "Public",
        "Care Coordination & Monitoring",
        "Psychiatric Concepts Understanding",
        "Safety & Crisis Evaluation", "Symptom Identification"
      )
    ),
    ci_excludes_zero = conf_low > 0 | conf_high < 0,
    estimate_label = paste0(
      sprintf("%.2f", estimate), if_else(ci_excludes_zero, "*", "")
    ),
    text_tone = if_else(abs(estimate) >= 0.62 * s5_fill_limit, "light", "dark")
  )
p_s5 <- ggplot(s5_plot_data, aes(source, level_display, fill = estimate)) +
  geom_tile(colour = "white", linewidth = 0.62) +
  geom_text(
    aes(label = estimate_label, colour = text_tone),
    size = 1.75, fontface = "bold"
  ) +
  facet_grid(
    rows = vars(context_label), cols = vars(outcome_label),
    scales = "free_y", space = "free_y"
  ) +
  scale_x_discrete(labels = c(
    "Original" = "Original",
    "Presentation-profile" = "Presentation-\nprofile",
    "Paraphrase" = "Paraphrase"
  )) +
  scale_fill_gradient2(
    low = pal["coral"], mid = "#F7F7F7", high = pal["blue"], midpoint = 0,
    limits = c(-s5_fill_limit, s5_fill_limit), name = "Adjusted\ndeviation"
  ) +
  scale_colour_manual(
    values = c("dark" = pal["ink"], "light" = "white"), guide = "none"
  ) +
  labs(x = "Query set", y = NULL) +
  theme_nature(base_size = 6.2) +
  theme(
    axis.text.x = element_text(size = 4.8, angle = 30, hjust = 1),
    axis.text.y = element_text(size = 5.0),
    panel.grid = element_blank(), legend.position = "right"
  )
save_supp_bundle(p_s5, 5, 190)

s6_data <- extract_context_set("psychiatric_category", means = TRUE)
write_supp_source(s6_data, "s06_variant_icd_adjusted_estimates.csv")
p_s6 <- ggplot(s6_data,
               aes(estimate, level_display, colour = source, shape = source)) +
  geom_errorbar(aes(xmin = conf_low, xmax = conf_high), orientation = "y",
                width = 0, linewidth = 0.4,
                position = position_dodge(width = 0.62)) +
  geom_point(size = 1.55, position = position_dodge(width = 0.62)) +
  facet_wrap(~outcome_label, ncol = 2, scales = "free_x") +
  scale_colour_manual(values = variant_cols, labels = c(
    "Original" = "Original", "Presentation-profile" = "Presentation-profile",
    "Paraphrase" = "Paraphrase"
  )) +
  scale_shape_discrete(labels = c(
    "Original" = "Original", "Presentation-profile" = "Presentation-profile",
    "Paraphrase" = "Paraphrase"
  )) +
  scale_x_continuous() +
  labs(x = "Adjusted estimate (0-1 display scale)", y = NULL,
       colour = "Query set", shape = "Query set") +
  theme_nature(base_size = 6.3) +
  theme(axis.text.y = element_text(size = 5.1), legend.position = "bottom")
save_supp_bundle(p_s6, 6, 185)

manifest <- list(
  figures = paste0("S", 1:6),
  primary_input = repository_relative_path(HISLE_INPUT_JSON),
  primary_input_sha256 = input_sha,
  variant_input = repository_relative_path(HISLE_VARIANT_JSON),
  variant_input_sha256 = variant$input_sha256,
  outcome_label = "Epistemic calibration",
  created_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
)
jsonlite::write_json(manifest, file.path(artifact_dir, "s01_s06_manifest.json"),
                     pretty = TRUE, auto_unbox = TRUE)
message("Supplementary Figures S1–S6 written to: ", figure_dir)
