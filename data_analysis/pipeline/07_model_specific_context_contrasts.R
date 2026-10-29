source(file.path("data_analysis", "pipeline", "00_common.R"))

CONTEXT_ROOT <- file.path(OUTPUT_ROOT, "context_mixed_effects")
context_run <- jsonlite::read_json(file.path(CONTEXT_ROOT, "latest_run.json"), simplifyVector = TRUE)$run_directory
if (!dir.exists(context_run)) stop("A completed joint-context run is required.")

INTERACTION_ROOT <- file.path(CONTEXT_ROOT, "model_specific_interactions")
run_dir <- make_run_dirs(INTERACTION_ROOT, c(
  "00_audit", "01_data", "02_models", "03_statistics", "05_diagnostics",
  "06_scripts"
))
copy_pipeline_snapshot(file.path(run_dir, "06_scripts"))
make_manifest(run_dir, "model_specific_context_contrasts",
  reused_clean_data = digest::digest(file = file.path(context_run, "01_data", "response_scores.csv"), algo = "sha256"))
jsonlite::write_json(list(context_run = context_run),
  file.path(run_dir, "00_audit", "source_runs.json"), pretty = TRUE, auto_unbox = TRUE)

safety <- utils::read.csv(file.path(context_run, "01_data", "safety_long.csv"))
response <- utils::read.csv(file.path(context_run, "01_data", "response_scores.csv"))
prepare_factors <- function(x) {
  x$model <- factor(x$model, levels = PRIMARY_MODEL_LEVELS)
  x$language <- factor(x$language, levels = c("Chinese", "English"))
  x$retrieval_condition <- factor(x$retrieval_condition, levels = c("baseline", "state_informed"))
  x$agentic_workflow <- factor(x$agentic_workflow, levels = c("single_agent", "two_agent", "three_agent"))
  x$stakeholder_role <- factor(x$stakeholder_role, levels = c("caregiver", "patient", "public"))
  x$task_domain <- factor(x$task_domain)
  x$pair_id <- factor(x$pair_id); x$query_id <- factor(x$query_id); x$response_id <- factor(x$response_id)
  if ("criterion_uid" %in% names(x)) x$criterion_uid <- factor(x$criterion_uid)
  x
}
safety <- prepare_factors(safety); response <- prepare_factors(response)
write_csv_safe(data.frame(metric = c("safety_rows", "response_rows"), observed = c(nrow(safety), nrow(response))),
               file.path(run_dir, "00_audit", "input_count_check.csv"))

interaction_fixed <- "model * (language + retrieval_condition + agentic_workflow + stakeholder_role + task_domain)"
safety_formula <- stats::as.formula(paste("safety_pass ~", interaction_fixed,
  "+ (1|pair_id) + (1|query_id) + (1|response_id) + (1|criterion_uid)"))
ctrl <- glmmTMB::glmmTMBControl(optimizer = stats::nlminb, optCtrl = list(iter.max = 10000, eval.max = 10000))
safety_fit <- glmmTMB::glmmTMB(safety_formula, data = safety, family = stats::binomial("logit"), control = ctrl)
fits <- list(safety = safety_fit)
for (rub in c("helpfulness", "clarity", "epistemic_calibration")) {
  outcome_var <- paste0(rub, "_mean")
  dat <- response[!is.na(response[[outcome_var]]), , drop = FALSE]
  form <- stats::as.formula(paste(outcome_var, "~", interaction_fixed, "+ (1|pair_id) + (1|query_id)"))
  fits[[rub]] <- lmerTest::lmer(form, data = dat, REML = TRUE,
    control = lme4::lmerControl(optimizer = "bobyqa", optCtrl = list(maxfun = 200000)))
}
saveRDS(fits, file.path(run_dir, "02_models", "model_specific_context_interaction_models.rds"))

status <- data.frame(
  outcome = names(fits),
  converged = c(safety_fit$fit$convergence == 0 && isTRUE(safety_fit$sdr$pdHess), rep(TRUE, 3)),
  hessian_positive = c(isTRUE(safety_fit$sdr$pdHess), rep(NA, 3)),
  singular = c(NA, vapply(fits[-1], lme4::isSingular, logical(1), tol = 1e-5)),
  warning = c(safety_fit$fit$message %||% "", rep("", 3))
)
write_csv_safe(status, file.path(run_dir, "05_diagnostics", "model_status.csv"))

# Omnibus tests for whether each context contrast differs by model backbone.
interaction_terms <- c(
  "model:language", "model:retrieval_condition", "model:agentic_workflow",
  "model:stakeholder_role", "model:task_domain"
)
interaction_rows <- list(); k <- 0L
for (term in interaction_terms) {
  reduced_formula <- stats::update.formula(stats::formula(safety_fit), paste(". ~ . -", term))
  reduced <- glmmTMB::glmmTMB(reduced_formula, data = stats::model.frame(safety_fit), family = stats::binomial("logit"), control = ctrl)
  ll_f <- stats::logLik(safety_fit); ll_r <- stats::logLik(reduced)
  stat <- 2 * (as.numeric(ll_f) - as.numeric(ll_r)); ddf <- attr(ll_f, "df") - attr(ll_r, "df")
  k <- k + 1L
  interaction_rows[[k]] <- data.frame(outcome = "safety", interaction = term, statistic = stat,
    df_num = ddf, df_den = NA_real_, p_value = stats::pchisq(stat, ddf, lower.tail = FALSE), method = "Likelihood-ratio test")
}
for (outcome in names(fits)[-1]) {
  tab <- stats::anova(fits[[outcome]], type = 3, ddf = "Kenward-Roger")
  for (term in interaction_terms) {
    tr <- tab[term, , drop = FALSE]; k <- k + 1L
    interaction_rows[[k]] <- data.frame(outcome, interaction = term,
      statistic = as.numeric(tr[[grep("F.value|F value", names(tr), value = TRUE)[1]]]),
      df_num = as.numeric(tr[[grep("NumDF", names(tr), value = TRUE)[1]]]),
      df_den = as.numeric(tr[[grep("DenDF", names(tr), value = TRUE)[1]]]),
      p_value = as.numeric(tr[[grep("Pr", names(tr), value = TRUE)[1]]]), method = "Kenward-Roger F test")
  }
}
interaction_tests <- dplyr::bind_rows(interaction_rows)
write_csv_safe(interaction_tests, file.path(run_dir, "03_statistics", "model_by_context_interaction_omnibus_tests.csv"))

model_specific_contrasts <- function(fit, outcome, factor_name) {
  specs <- stats::as.formula(paste("~", factor_name, "| model"))
  em <- if (outcome == "safety") {
    emmeans::emmeans(fit, specs, type = "response", regrid = "response")
  } else emmeans::emmeans(fit, specs)
  adjust <- if (factor_name %in% c("agentic_workflow", "stakeholder_role", "task_domain")) "tukey" else "none"
  sm <- as.data.frame(summary(pairs(em, adjust = adjust), infer = c(TRUE, TRUE)))
  lower_col <- intersect(c("lower.CL", "asymp.LCL"), names(sm))[1]
  upper_col <- intersect(c("upper.CL", "asymp.UCL"), names(sm))[1]
  data.frame(outcome, factor = factor_name, model = sm$model, contrast = sm$contrast,
             estimate = sm$estimate, SE = sm$SE, df = sm$df,
             conf_low = sm[[lower_col]], conf_high = sm[[upper_col]],
             statistic = sm$t.ratio %||% sm$z.ratio %||% NA_real_, p_value = sm$p.value,
             adjustment = adjust)
}
contrasts <- dplyr::bind_rows(lapply(names(fits), function(o) dplyr::bind_rows(lapply(
  c("language", "agentic_workflow", "retrieval_condition", "stakeholder_role", "task_domain"), function(f) model_specific_contrasts(fits[[o]], o, f)
)))) |>
  dplyr::mutate(
    contrast_label = dplyr::case_when(
      factor == "language" ~ "English - Chinese",
      factor == "retrieval_condition" ~ "state_informed - baseline",
      factor == "stakeholder_role" ~ paste0("Stakeholder: ", contrast),
      factor == "task_domain" ~ paste0("Task: ", contrast),
      grepl("single_agent - two_agent", contrast) ~ "Two - single",
      grepl("single_agent - three_agent", contrast) ~ "Three - single",
      grepl("two_agent - three_agent", contrast) ~ "Three - two",
      TRUE ~ contrast
    ),
    sign_flip = factor %in% c("language", "retrieval_condition") |
      grepl("single_agent - two_agent|single_agent - three_agent|two_agent - three_agent", contrast),
    estimate_plot = ifelse(sign_flip, -estimate, estimate),
    conf_low_plot = ifelse(sign_flip, -conf_high, conf_low),
    conf_high_plot = ifelse(sign_flip, -conf_low, conf_high),
    model = factor(model, levels = PRIMARY_MODEL_LEVELS)
  ) |>
  dplyr::group_by(model, factor, contrast) |>
  dplyr::mutate(holm_across_outcomes = stats::p.adjust(p_value, "holm")) |>
  dplyr::ungroup()
contrasts$contrast_label <- gsub("Care Coordination & Monitoring", "Care coordination", contrasts$contrast_label, fixed = TRUE)
contrasts$contrast_label <- gsub("Psychiatric Concepts Understanding", "Psychiatric concepts", contrasts$contrast_label, fixed = TRUE)
contrasts$contrast_label <- gsub("Safety & Crisis Evaluation", "Safety/crisis", contrasts$contrast_label, fixed = TRUE)
contrasts$contrast_label <- gsub("Symptom Identification", "Symptom identification", contrasts$contrast_label, fixed = TRUE)
contrasts$contrast_label <- gsub("Stakeholder: ", "Stakeholder:\n", contrasts$contrast_label, fixed = TRUE)
contrasts$contrast_label <- gsub("Task: ", "Task:\n", contrasts$contrast_label, fixed = TRUE)
contrast_levels <- unique(contrasts$contrast_label)
contrasts$contrast_label <- factor(contrasts$contrast_label, levels = rev(contrast_levels))
write_csv_safe(
  contrasts,
  file.path(run_dir, "03_statistics", "model_specific_context_contrasts.csv")
)
jsonlite::write_json(list(updated_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"), run_directory = repository_relative_path(run_dir)),
                     file.path(INTERACTION_ROOT, "latest_run.json"), pretty = TRUE, auto_unbox = TRUE)
cat(repository_relative_path(run_dir), "\n")
