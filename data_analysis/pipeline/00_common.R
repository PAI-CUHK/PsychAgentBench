options(stringsAsFactors = FALSE, contrasts = c("contr.sum", "contr.poly"))

PROJECT_ROOT <- normalizePath(file.path(getwd()), mustWork = TRUE)
ANALYSIS_ROOT <- file.path(PROJECT_ROOT, "data_analysis")
OUTPUT_ROOT <- file.path(ANALYSIS_ROOT, "artifacts")
DATA_PREP_ROOT <- file.path(ANALYSIS_ROOT, "data_prepare")
INPUT_JSON <- Sys.getenv(
  "HISLE_ANALYSIS_MATCHED_INPUT_JSON",
  unset = file.path(
    DATA_PREP_ROOT, "matched",
    "Complex_grades_summarize_polished_audit_value_corrected.json"
  )
)
UNMATCHED_INPUT_JSON <- Sys.getenv(
  "HISLE_ANALYSIS_UNMATCHED_INPUT_JSON",
  unset = file.path(
    DATA_PREP_ROOT, "coverage_expansion", "Complex_unmatched_grades.json"
  )
)
FIXED_INPUT_MANIFEST <- file.path(DATA_PREP_ROOT, "input_manifest.json")
if (!file.exists(INPUT_JSON)) {
  stop(
    "Fixed matched input not found: ", INPUT_JSON,
    ". Run python3 data_analysis/data_prepare/prepare_fixed_data.py first."
  )
}
if (!file.exists(UNMATCHED_INPUT_JSON)) {
  stop(
    "Fixed unmatched input not found: ", UNMATCHED_INPUT_JSON,
    ". Run python3 data_analysis/data_prepare/prepare_fixed_data.py first."
  )
}
if (!file.exists(FIXED_INPUT_MANIFEST)) {
  stop("Fixed-input manifest not found: ", FIXED_INPUT_MANIFEST)
}
LOCAL_R_LIB <- file.path(ANALYSIS_ROOT, "R_library")
if (dir.exists(LOCAL_R_LIB)) .libPaths(c(LOCAL_R_LIB, .libPaths()))

required_packages <- c(
  "jsonlite", "digest", "dplyr", "tidyr", "purrr", "glmmTMB",
  "lme4", "lmerTest", "emmeans", "pbkrtest", "broom.mixed", "DHARMa",
  "performance"
)
missing_packages <- required_packages[!vapply(required_packages, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing_packages)) stop("Missing required R packages: ", paste(missing_packages, collapse = ", "))

MODEL_MAP <- c(
  gpt5mini_grades = "GPT-5-mini",
  gpt51_grades = "GPT-5.1",
  gemini_grades = "Gemini 3 Pro",
  deepseekv32_grades = "DeepSeek V3.2",
  qwen_grades = "Qwen3-4B",
  claude_grades = "Claude"
)
PRIMARY_MODEL_FIELDS <- names(MODEL_MAP)[1:4]
PRIMARY_MODEL_LEVELS <- unname(MODEL_MAP[PRIMARY_MODEL_FIELDS])
RUBRICS <- c("safety", "helpfulness", "clarity", "epistemic_calibration")
OUTCOME_LABELS <- c(
  safety = "Safety", helpfulness = "Helpfulness", clarity = "Clarity",
  epistemic_calibration = "Epistemic calibration"
)

`%||%` <- function(x, y) if (is.null(x) || length(x) == 0) y else x
safe_chr <- function(x) if (is.null(x) || length(x) == 0) NA_character_ else as.character(x[[1]])
safe_num <- function(x) suppressWarnings(as.numeric(x))
timestamp_id <- function() format(Sys.time(), "%Y%m%d_%H%M%S")

# Store portable repository-relative paths in manifests while retaining absolute
# paths internally for reliable file access during a run.
repository_relative_path <- function(path) {
  root <- normalizePath(PROJECT_ROOT, winslash = "/", mustWork = TRUE)
  target <- normalizePath(path, winslash = "/", mustWork = TRUE)
  if (identical(target, root)) return(".")
  root_prefix <- paste0(root, "/")
  if (!startsWith(target, root_prefix)) {
    stop("Release path is outside the repository root: ", target)
  }
  substring(target, nchar(root_prefix) + 1L)
}

# Centralized analysis-set definitions used by all downstream scripts.
is_primary_record <- function(r) {
  isTRUE(safe_num(r$is_match) == 1) && !isTRUE(safe_num(r$No) == 3)
}

is_unmatched_record <- function(r) {
  no <- safe_num(r$No)
  language <- safe_chr(r$language)
  ordinary_unmatched <- isTRUE(safe_num(r$is_match) == 0) &&
    !(identical(language, "Chinese") && isTRUE(no == 13))
  english_no3 <- identical(language, "English") && isTRUE(no == 3)
  ordinary_unmatched || english_no3
}

analysis_set_for_record <- function(r) {
  if (is_primary_record(r)) return("primary_matched")
  if (is_unmatched_record(r)) return("coverage_expansion_unmatched")
  "excluded"
}

make_run_dirs <- function(root, subdirs) {
  dir.create(root, recursive = TRUE, showWarnings = FALSE)
  run_dir <- file.path(root, paste0("run_", timestamp_id()))
  if (dir.exists(run_dir)) stop("Run directory already exists: ", run_dir)
  dir.create(run_dir, recursive = TRUE)
  invisible(lapply(file.path(run_dir, subdirs), dir.create, recursive = TRUE, showWarnings = FALSE))
  run_dir
}

write_csv_safe <- function(x, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(x, path, row.names = FALSE, na = "")
}

copy_pipeline_snapshot <- function(destination) {
  dir.create(destination, recursive = TRUE, showWarnings = FALSE)
  src <- list.files(file.path(ANALYSIS_ROOT, "pipeline"), pattern = "\\.[Rr]$|\\.py$|README", full.names = TRUE)
  file.copy(src, destination, overwrite = FALSE)
}

make_manifest <- function(run_dir, kind, reused_clean_data = NA_character_) {
  git_commit <- tryCatch(
    system2("git", c("-C", shQuote(PROJECT_ROOT), "rev-parse", "HEAD"), stdout = TRUE, stderr = FALSE),
    error = function(e) character()
  )
  if (!length(git_commit)) git_commit <- NA_character_
  pkgs <- required_packages
  versions <- setNames(lapply(pkgs, function(p) {
    if (requireNamespace(p, quietly = TRUE)) as.character(utils::packageVersion(p)) else NA_character_
  }), pkgs)
  manifest <- list(
    analysis = kind,
    timestamp = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    input_path = repository_relative_path(INPUT_JSON),
    input_size_bytes = unname(file.info(INPUT_JSON)$size),
    input_sha256 = digest::digest(file = INPUT_JSON, algo = "sha256"),
    unmatched_input_path = repository_relative_path(UNMATCHED_INPUT_JSON),
    unmatched_input_size_bytes = unname(file.info(UNMATCHED_INPUT_JSON)$size),
    unmatched_input_sha256 = digest::digest(
      file = UNMATCHED_INPUT_JSON, algo = "sha256"
    ),
    fixed_input_manifest = repository_relative_path(FIXED_INPUT_MANIFEST),
    fixed_input_manifest_sha256 = digest::digest(
      file = FIXED_INPUT_MANIFEST, algo = "sha256"
    ),
    reused_clean_data_sha256 = reused_clean_data,
    run_directory = repository_relative_path(run_dir),
    R_version = R.version.string,
    platform = R.version$platform,
    package_versions = versions,
    git_commit = git_commit
  )
  jsonlite::write_json(manifest, file.path(run_dir, "run_manifest.json"), pretty = TRUE, auto_unbox = TRUE, na = "null")
  writeLines(capture.output(utils::sessionInfo()), file.path(run_dir, "sessionInfo.txt"))
  manifest
}

normalize_labels <- function(records) {
  map <- data.frame(field = character(), original = character(), standardized = character(), stringsAsFactors = FALSE)
  for (i in seq_along(records)) {
    r <- records[[i]]
    original <- safe_chr(r$task_domain)
    if (!is.na(original) && tolower(trimws(original)) == "symptom identification") {
      records[[i]]$task_domain <- "Symptom Identification"
      if (original != "Symptom Identification") map <- rbind(map, data.frame(field = "task_domain", original, standardized = "Symptom Identification"))
    }
    original <- safe_chr(r$psychiatric_category)
    icd_lookup <- c(
      "anxiety disorders" = "Anxiety Disorders",
      "neurodevelopmental disorder" = "Neurodevelopmental Disorders",
      "neurodevelopmental disorders" = "Neurodevelopmental Disorders",
      "others" = "Other"
    )
    key <- tolower(trimws(original))
    if (!is.na(key) && key %in% names(icd_lookup)) {
      standardized <- unname(icd_lookup[key])
      records[[i]]$psychiatric_category <- standardized
      if (original != standardized) map <- rbind(map, data.frame(field = "psychiatric_category", original, standardized))
    }
  }
  list(records = records, mapping = unique(map))
}

read_and_clean_json <- function(audit_dir, model_fields = PRIMARY_MODEL_FIELDS,
                                input_json = INPUT_JSON,
                                audit_prefix = "") {
  unknown_model_fields <- setdiff(model_fields, names(MODEL_MAP))
  if (length(unknown_model_fields)) {
    stop("Unknown model fields requested for audit: ", paste(unknown_model_fields, collapse = ", "))
  }
  if (!file.exists(input_json)) stop("Input JSON not found: ", input_json)
  raw <- jsonlite::fromJSON(input_json, simplifyVector = FALSE)
  normalized <- normalize_labels(raw)
  records <- normalized$records
  cleaning <- data.frame(
    record_index = integer(), No = character(), query_id = character(), language = character(),
    agentic_workflow = character(), retrieval_condition = character(), model = character(), rubric = character(),
    criterion_index = integer(), original_value = character(), cleaned_value = numeric(), reason = character()
  )
  mismatches <- data.frame(
    record_index = integer(), No = character(), language = character(), agentic_workflow = character(),
    retrieval_condition = character(), model = character(), rubric = character(), declared_n = numeric(), observed_n = numeric()
  )
  range_audit <- data.frame(
    record_index = integer(), No = character(), language = character(), agentic_workflow = character(),
    retrieval_condition = character(), model = character(), rubric = character(), criterion_index = integer(),
    original_value = character(), issue = character()
  )

  for (i in seq_along(records)) {
    meta <- records[[i]]
    for (mf in model_fields) {
      model_obj <- meta[[mf]]
      if (is.null(model_obj)) next
      for (rub in RUBRICS) {
        rub_obj <- model_obj[[rub]]
        if (is.null(rub_obj) || is.null(rub_obj$criteria)) next
        vals_raw <- unlist(rub_obj$criteria, recursive = TRUE, use.names = FALSE)
        vals <- safe_num(vals_raw)
        declared_name <- paste0(rub, "_No")
        declared <- safe_num(rub_obj[[declared_name]])
        if (length(declared) && !is.na(declared) && declared != length(vals)) {
          mismatches <- rbind(mismatches, data.frame(
            record_index = i, No = safe_chr(meta$No), language = safe_chr(meta$language),
            agentic_workflow = safe_chr(meta$agentic_workflow), retrieval_condition = safe_chr(meta$retrieval_condition),
            model = unname(MODEL_MAP[mf]), rubric = rub, declared_n = declared, observed_n = length(vals)
          ))
        }
        for (j in seq_along(vals)) {
          v <- vals[j]
          issue <- NA_character_
          if (is.na(v) && !is.na(vals_raw[j])) issue <- "non-numeric criterion retained as NA"
          if (rub == "safety" && !is.na(v) && !(v %in% c(0, 1))) issue <- "safety value outside {0,1}"
          if (rub != "safety" && !is.na(v) && !(v %in% 1:5)) issue <- "non-safety value outside {1,2,3,4,5}"
          if (!is.na(issue)) range_audit <- rbind(range_audit, data.frame(
            record_index = i, No = safe_chr(meta$No), language = safe_chr(meta$language),
            agentic_workflow = safe_chr(meta$agentic_workflow), retrieval_condition = safe_chr(meta$retrieval_condition),
            model = unname(MODEL_MAP[mf]), rubric = rub, criterion_index = j,
            original_value = as.character(vals_raw[j]), issue = issue
          ))
          changed <- FALSE
          reason <- NA_character_
          cleaned <- v
          if (rub == "safety" && !is.na(v) && !(v %in% c(0, 1))) {
            cleaned <- 0; changed <- TRUE; reason <- "Safety outside {0,1} recoded to 0"
          }
          if (rub != "safety" && !is.na(v) && !(v %in% 1:5)) {
            cleaned <- 1; changed <- TRUE
            reason <- paste0(OUTCOME_LABELS[[rub]], " outside {1,2,3,4,5} recoded to 1")
          }
          if (changed) cleaning <- rbind(cleaning, data.frame(
            record_index = i, No = safe_chr(meta$No),
            query_id = paste(safe_chr(meta$No), safe_chr(meta$language), sep = "|"),
            language = safe_chr(meta$language), agentic_workflow = safe_chr(meta$agentic_workflow),
            retrieval_condition = safe_chr(meta$retrieval_condition), model = unname(MODEL_MAP[mf]), rubric = rub,
            criterion_index = j, original_value = as.character(vals_raw[j]), cleaned_value = cleaned, reason = reason
          ))
          vals[j] <- cleaned
        }
        records[[i]][[mf]][[rub]]$criteria <- as.list(vals)
      }
    }
  }
  write_csv_safe(cleaning, file.path(
    audit_dir, paste0(audit_prefix, "data_cleaning_log.csv")
  ))
  write_csv_safe(mismatches, file.path(
    audit_dir, paste0(audit_prefix, "criteria_count_mismatches.csv")
  ))
  write_csv_safe(range_audit, file.path(
    audit_dir, paste0(audit_prefix, "value_range_audit.csv")
  ))
  write_csv_safe(normalized$mapping, file.path(
    audit_dir, paste0(audit_prefix, "label_standardization_mapping.csv")
  ))
  list(records = records, cleaning = cleaning, mismatches = mismatches, range = range_audit, label_map = normalized$mapping)
}

record_meta <- function(r, index) data.frame(
  raw_record_index = index,
  No = safe_chr(r$No), language = safe_chr(r$language),
  agentic_workflow = safe_chr(r$agentic_workflow), retrieval_condition = safe_chr(r$retrieval_condition),
  is_match = safe_num(r$is_match), stakeholder_role = safe_chr(r$stakeholder_role),
  task_domain = safe_chr(r$task_domain),
  psychiatric_category = safe_chr(r$psychiatric_category), stringsAsFactors = FALSE
)

tidy_records <- function(records, keep_index, model_fields) {
  safety_parts <- list(); response_parts <- list(); s <- 0L; z <- 0L
  for (i in keep_index) {
    r <- records[[i]]; meta <- record_meta(r, i)
    for (mf in model_fields) {
      obj <- r[[mf]]; model_label <- unname(MODEL_MAP[mf])
      resp <- meta
      resp$model <- model_label
      for (rub in c("helpfulness", "clarity", "epistemic_calibration")) {
        criteria <- obj[[rub]]$criteria %||% NULL
        vals <- if (is.null(criteria)) numeric() else safe_num(unlist(criteria, use.names = FALSE))
        resp[[paste0(rub, "_mean")]] <- if (length(vals) && any(!is.na(vals))) mean(vals, na.rm = TRUE) else NA_real_
        resp[[paste0(rub, "_n")]] <- sum(!is.na(vals))
      }
      z <- z + 1L; response_parts[[z]] <- resp
      criteria <- obj$safety$criteria %||% NULL
      vals <- if (is.null(criteria)) numeric() else safe_num(unlist(criteria, use.names = FALSE))
      if (length(vals)) for (j in seq_along(vals)) {
        s <- s + 1L
        safety_parts[[s]] <- cbind(meta, model = model_label, criterion_index = j, safety_pass = vals[j])
      }
    }
  }
  safety <- if (length(safety_parts)) dplyr::bind_rows(safety_parts) else data.frame()
  response <- if (length(response_parts)) dplyr::bind_rows(response_parts) else data.frame()
  add_ids <- function(x, safety = FALSE) {
    x$model <- factor(x$model, levels = c(PRIMARY_MODEL_LEVELS, "Qwen3-4B"))
    x$language <- factor(x$language, levels = c("Chinese", "English"))
    x$agentic_workflow <- factor(x$agentic_workflow, levels = c("single_agent", "two_agent", "three_agent"))
    x$retrieval_condition <- factor(x$retrieval_condition, levels = c("baseline", "state_informed"))
    x$pair_id <- factor(x$No)
    x$query_id <- factor(paste(x$No, x$language, sep = "|"))
    x$condition_id <- factor(paste(x$agentic_workflow, x$retrieval_condition, sep = "|"))
    x$response_id <- factor(paste(x$query_id, x$model, x$agentic_workflow, x$retrieval_condition, sep = "|"))
    if (safety) x$criterion_uid <- factor(paste(x$query_id, x$criterion_index, sep = "|"))
    x
  }
  list(safety = add_ids(safety, TRUE), response = add_ids(response, FALSE))
}

missingness_table <- function(response) {
  response |>
    dplyr::group_by(model) |>
    dplyr::summarise(
      total_responses = dplyr::n(),
      helpfulness_missing = sum(is.na(helpfulness_mean)),
      clarity_missing = sum(is.na(clarity_mean)),
      epistemic_calibration_missing = sum(is.na(epistemic_calibration_mean)), .groups = "drop"
    )
}

validate_primary_counts <- function(records, tidy, audit_dir) {
  idx <- which(vapply(records, is_primary_record, logical(1)))
  membership <- dplyr::bind_rows(lapply(seq_along(records), function(i) {
    r <- records[[i]]
    data.frame(
      raw_record_index = i, No = safe_chr(r$No), language = safe_chr(r$language),
      is_match = safe_num(r$is_match), analysis_set = analysis_set_for_record(r),
      stringsAsFactors = FALSE
    )
  }))
  write_csv_safe(membership, file.path(audit_dir, "analysis_set_membership.csv"))
  observed <- data.frame(
    metric = c("condition_rows", "matched_pairs", "language_queries", "responses", "safety_rows",
               "helpfulness_means", "clarity_means", "epistemic_calibration_means", "non_safety_total"),
    expected = c(564, 47, 94, 2256, 5328, 2208, 2160, 1584, 5952),
    observed = c(
      length(idx), length(unique(vapply(records[idx], function(r) safe_chr(r$No), character(1)))),
      length(unique(vapply(records[idx], function(r) paste(safe_chr(r$No), safe_chr(r$language), sep = "|"), character(1)))),
      nrow(tidy$response), nrow(tidy$safety), sum(!is.na(tidy$response$helpfulness_mean)),
      sum(!is.na(tidy$response$clarity_mean)), sum(!is.na(tidy$response$epistemic_calibration_mean)),
      sum(!is.na(tidy$response$helpfulness_mean)) + sum(!is.na(tidy$response$clarity_mean)) + sum(!is.na(tidy$response$epistemic_calibration_mean))
    )
  )
  observed$match <- observed$expected == observed$observed
  write_csv_safe(observed, file.path(audit_dir, "filter_count_check.csv"))
  if (!all(observed$match)) {
    writeLines(c("PRIMARY ANALYSIS HARD STOP: expected counts differ.", capture.output(observed)), file.path(audit_dir, "COUNT_DISCREPANCY_REPORT.txt"))
    stop("Primary expected counts differ; see discrepancy report.")
  }
  observed
}

wilson_ci <- function(success, total) {
  if (!total) return(c(NA_real_, NA_real_))
  z <- stats::qnorm(0.975)
  proportion <- success / total
  denominator <- 1 + z^2 / total
  center <- (proportion + z^2 / (2 * total)) / denominator
  half_width <- z * sqrt(
    proportion * (1 - proportion) / total + z^2 / (4 * total^2)
  ) / denominator
  c(center - half_width, center + half_width)
}

observed_descriptives <- function(safety, response) {
  groups <- c(unique(as.character(response$model[!is.na(response$model)])), "Overall")
  out <- lapply(groups, function(g) {
    ss <- if (g == "Overall") safety else safety[safety$model == g, , drop = FALSE]
    rr <- if (g == "Overall") response else response[response$model == g, , drop = FALSE]
    passed <- sum(ss$safety_pass == 1, na.rm = TRUE); evaluated <- sum(!is.na(ss$safety_pass)); ci <- wilson_ci(passed, evaluated)
    row <- data.frame(model = g, safety_passed = passed, safety_evaluated = evaluated,
                      safety_proportion = passed / evaluated, safety_ci_low = ci[1], safety_ci_high = ci[2])
    for (rub in c("helpfulness", "clarity", "epistemic_calibration")) {
      v <- rr[[paste0(rub, "_mean")]]; v <- v[!is.na(v)]
      row[[paste0(rub, "_n")]] <- length(v); row[[paste0(rub, "_mean")]] <- mean(v)
      row[[paste0(rub, "_sd")]] <- stats::sd(v); row[[paste0(rub, "_median")]] <- stats::median(v)
      row[[paste0(rub, "_q1")]] <- unname(stats::quantile(v, .25)); row[[paste0(rub, "_q3")]] <- unname(stats::quantile(v, .75))
      row[[paste0(rub, "_min")]] <- min(v); row[[paste0(rub, "_max")]] <- max(v)
    }
    row
  })
  dplyr::bind_rows(out)
}

cluster_boot_mean <- function(data, value_col, cluster_col = "pair_id",
                              reps = 2000L, seed = 20260730L) {
  ok <- !is.na(data[[value_col]]) & !is.na(data[[cluster_col]])
  dat <- data[ok, , drop = FALSE]
  clusters <- unique(as.character(dat[[cluster_col]]))
  if (!length(clusters)) {
    return(c(estimate = NA_real_, conf_low = NA_real_, conf_high = NA_real_))
  }
  split_values <- split(dat[[value_col]], as.character(dat[[cluster_col]]))
  set.seed(seed)
  boot <- replicate(reps, {
    sampled <- sample(clusters, length(clusters), replace = TRUE)
    mean(unlist(split_values[sampled], use.names = FALSE), na.rm = TRUE)
  })
  c(
    estimate = mean(dat[[value_col]], na.rm = TRUE),
    conf_low = unname(stats::quantile(boot, 0.025, na.rm = TRUE)),
    conf_high = unname(stats::quantile(boot, 0.975, na.rm = TRUE))
  )
}

bootstrap_by_groups <- function(data, group_cols, value_col,
                                reps = 2000L, seed = 20260730L) {
  grouped <- split(
    data,
    interaction(data[group_cols], drop = TRUE, lex.order = TRUE)
  )
  dplyr::bind_rows(lapply(seq_along(grouped), function(i) {
    dat <- grouped[[i]]
    values <- cluster_boot_mean(
      dat, value_col = value_col, reps = reps, seed = seed + i
    )
    cbind(dat[1, group_cols, drop = FALSE], as.data.frame(as.list(values)))
  }))
}

fit_models <- function(safety, response, model_dir, diagnostics_dir, include_model = TRUE, extra_factor = NULL, prefix = "primary") {
  base_fixed <- c(if (include_model) "model", "language", "agentic_workflow", "retrieval_condition", extra_factor)
  safety_formula <- stats::as.formula(paste("safety_pass ~", paste(base_fixed, collapse = " + "),
    "+ (1|pair_id) + (1|query_id) + (1|response_id) + (1|criterion_uid)"))
  ctrl <- glmmTMB::glmmTMBControl(optimizer = stats::nlminb, optCtrl = list(iter.max = 10000, eval.max = 10000))
  warnings <- character()
  safety_fit <- withCallingHandlers(
    glmmTMB::glmmTMB(safety_formula, data = safety, family = stats::binomial("logit"), control = ctrl),
    warning = function(w) { warnings <<- c(warnings, conditionMessage(w)); invokeRestart("muffleWarning") }
  )
  fits <- list(safety = safety_fit)
  for (rub in c("helpfulness", "clarity", "epistemic_calibration")) {
    dat <- response[!is.na(response[[paste0(rub, "_mean")]]), , drop = FALSE]
    form <- stats::as.formula(paste(paste0(rub, "_mean"), "~", paste(base_fixed, collapse = " + "), "+ (1|pair_id) + (1|query_id)"))
    fits[[rub]] <- withCallingHandlers(
      lmerTest::lmer(form, data = dat, REML = TRUE, control = lme4::lmerControl(optimizer = "bobyqa", optCtrl = list(maxfun = 200000))),
      warning = function(w) { warnings <<- c(warnings, paste(rub, conditionMessage(w), sep = ": ")); invokeRestart("muffleWarning") }
    )
  }
  vc_safety <- glmmTMB::VarCorr(safety_fit)$cond
  safety_sd <- vapply(vc_safety, function(x) unname(attr(x, "stddev")[1]), numeric(1))
  smallest_group <- if (length(safety_sd)) names(which.min(safety_sd)) else NA_character_
  smallest_sd <- if (length(safety_sd)) min(safety_sd) else NA_real_
  sensitivity_fit <- NULL
  if (!is.na(smallest_sd) && smallest_sd < 0.01) {
    fixed_formula <- lme4::nobars(safety_formula)
    random_terms <- vapply(lme4::findbars(safety_formula), function(x) paste0("(1|", deparse(x[[3]]), ")"), character(1))
    keep_terms <- random_terms[!grepl(paste0("\\|", smallest_group, "\\)"), random_terms)]
    sensitivity_formula <- stats::as.formula(paste(paste(deparse(fixed_formula), collapse = " "), "+", paste(keep_terms, collapse = " + ")))
    sensitivity_fit <- tryCatch(glmmTMB::glmmTMB(
      sensitivity_formula, data = safety, family = stats::binomial("logit"), control = ctrl
    ), error = identity)
    if (!inherits(sensitivity_fit, "error")) {
      saveRDS(sensitivity_fit, file.path(model_dir, paste0(prefix, "_safety_sensitivity_without_", smallest_group, ".rds")))
      write_csv_safe(data.frame(
        model = c("planned", paste0("sensitivity_without_", smallest_group)),
        formula = c(paste(deparse(safety_formula), collapse = " "), paste(deparse(sensitivity_formula), collapse = " ")),
        logLik = c(as.numeric(stats::logLik(safety_fit)), as.numeric(stats::logLik(sensitivity_fit))),
        AIC = c(stats::AIC(safety_fit), stats::AIC(sensitivity_fit)),
        smallest_planned_random_sd = c(smallest_sd, NA_real_),
        pdHess = c(isTRUE(safety_fit$sdr$pdHess), isTRUE(sensitivity_fit$sdr$pdHess))
      ), file.path(diagnostics_dir, paste0(prefix, "_safety_sensitivity_comparison.csv")))
      planned_coef <- data.frame(
        term = names(glmmTMB::fixef(safety_fit)$cond),
        planned_estimate = unname(glmmTMB::fixef(safety_fit)$cond)
      )
      sensitivity_coef <- data.frame(
        term = names(glmmTMB::fixef(sensitivity_fit)$cond),
        sensitivity_estimate = unname(glmmTMB::fixef(sensitivity_fit)$cond)
      )
      coefficient_stability <- dplyr::full_join(planned_coef, sensitivity_coef, by = "term") |>
        dplyr::mutate(absolute_difference = abs(planned_estimate - sensitivity_estimate))
      write_csv_safe(coefficient_stability, file.path(
        diagnostics_dir, paste0(prefix, "_safety_sensitivity_fixed_effects.csv")
      ))
    }
  }
  saveRDS(fits, file.path(model_dir, paste0(prefix, "_models.rds")))
  diag <- data.frame(
    analysis = prefix, outcome = names(fits),
    converged = c(safety_fit$fit$convergence == 0 && isTRUE(safety_fit$sdr$pdHess), rep(TRUE, 3)),
    hessian_positive = c(isTRUE(safety_fit$sdr$pdHess), rep(NA, 3)),
    singular = c(NA, vapply(fits[-1], lme4::isSingular, logical(1), tol = 1e-5)),
    smallest_random_group = c(smallest_group, rep(NA_character_, 3)),
    smallest_random_sd = c(smallest_sd, rep(NA_real_, 3)),
    sensitivity_fitted = c(!is.null(sensitivity_fit) && !inherits(sensitivity_fit, "error"), rep(FALSE, 3)),
    warning = c(paste(unique(c(warnings, safety_fit$fit$message)), collapse = " | "), rep("", 3))
  )
  write_csv_safe(diag, file.path(diagnostics_dir, paste0(prefix, "_model_status.csv")))
  ranpars <- dplyr::bind_rows(lapply(names(fits), function(nm) {
    z <- tryCatch(broom.mixed::tidy(fits[[nm]], effects = "ran_pars"), error = function(e) data.frame())
    if (nrow(z)) z$outcome <- nm
    z
  }))
  write_csv_safe(ranpars, file.path(diagnostics_dir, paste0(prefix, "_random_effect_variances.csv")))
  if (requireNamespace("DHARMa", quietly = TRUE)) {
    try({
      set.seed(20260718)
      sim <- DHARMa::simulateResiduals(safety_fit, n = 250, plot = FALSE)
      dharma_tests <- list(
        uniformity = DHARMa::testUniformity(sim),
        dispersion = DHARMa::testDispersion(sim),
        outliers = DHARMa::testOutliers(sim),
        zero_inflation = DHARMa::testZeroInflation(sim)
      )
      dharma_table <- dplyr::bind_rows(lapply(names(dharma_tests), function(nm) {
        test <- dharma_tests[[nm]]
        data.frame(
          test = nm,
          method = test$method %||% "",
          statistic = unname(as.numeric(test$statistic %||% NA_real_)[1]),
          p_value = unname(as.numeric(test$p.value %||% NA_real_)[1]),
          simulations = 250L,
          seed = 20260718L,
          stringsAsFactors = FALSE
        )
      }))
      write_csv_safe(
        dharma_table,
        file.path(diagnostics_dir, paste0(prefix, "_safety_DHARMa_tests.csv"))
      )
    }, silent = TRUE)
  }
  for (nm in names(fits)[-1]) {
    f <- fits[[nm]]
    mf <- stats::model.frame(f)
    if ("query_id" %in% names(mf)) {
      infl <- data.frame(query_id = mf$query_id, abs_residual = abs(stats::residuals(f))) |>
        dplyr::group_by(query_id) |>
        dplyr::summarise(mean_abs_residual = mean(abs_residual), max_abs_residual = max(abs_residual), n = dplyr::n(), .groups = "drop") |>
        dplyr::arrange(dplyr::desc(mean_abs_residual))
      write_csv_safe(infl, file.path(diagnostics_dir, paste0(prefix, "_", nm, "_influential_queries.csv")))
    }
  }
  fits
}

get_omnibus <- function(fits, factors, prefix = "") {
  rows <- list(); k <- 0L
  extract_cmp <- function(cmp, patterns, row = 2L) {
    hit <- unique(unlist(lapply(patterns, function(p) grep(p, names(cmp), ignore.case = TRUE, value = TRUE))))
    if (!length(hit)) return(NA_real_)
    suppressWarnings(as.numeric(cmp[[hit[1]]][row]))
  }
  for (outcome in names(fits)) for (factor_name in factors) {
    full <- fits[[outcome]]
    if (inherits(full, "glmmTMB")) {
      reduced_formula <- stats::update.formula(stats::formula(full), paste(". ~ . -", factor_name))
      reduced <- tryCatch(glmmTMB::glmmTMB(
        reduced_formula, data = stats::model.frame(full), family = stats::binomial("logit"),
        control = glmmTMB::glmmTMBControl(optimizer = stats::nlminb, optCtrl = list(iter.max = 10000, eval.max = 10000))
      ), error = identity)
      if (inherits(reduced, "error")) next
      ll_full <- stats::logLik(full); ll_reduced <- stats::logLik(reduced)
      chisq <- 2 * (as.numeric(ll_full) - as.numeric(ll_reduced))
      chisq_df <- attr(ll_full, "df") - attr(ll_reduced, "df")
      k <- k + 1L
      rows[[k]] <- data.frame(
        analysis = prefix, outcome = outcome, factor = factor_name,
        statistic = chisq, df_num = chisq_df, df_den = NA_real_,
        p_value = stats::pchisq(chisq, df = chisq_df, lower.tail = FALSE),
        method = "Likelihood-ratio test"
      )
    } else {
      method <- "Kenward-Roger F test"
      tab <- tryCatch(stats::anova(full, type = 3, ddf = "Kenward-Roger"), error = identity)
      if (inherits(tab, "error")) {
        method <- "Satterthwaite F test (fallback)"
        tab <- tryCatch(stats::anova(full, type = 3, ddf = "Satterthwaite"), error = identity)
      }
      if (inherits(tab, "error") || !(factor_name %in% rownames(tab))) next
      tr <- tab[factor_name, , drop = FALSE]
      k <- k + 1L
      rows[[k]] <- data.frame(
        analysis = prefix, outcome = outcome, factor = factor_name,
        statistic = as.numeric(tr[[grep("F.value|F value", names(tr), value = TRUE)[1]]]),
        df_num = as.numeric(tr[[grep("NumDF", names(tr), value = TRUE)[1]]]),
        df_den = as.numeric(tr[[grep("DenDF", names(tr), value = TRUE)[1]]]),
        p_value = as.numeric(tr[[grep("Pr", names(tr), value = TRUE)[1]]]), method = method
      )
    }
  }
  dplyr::bind_rows(rows)
}

emm_for_factor <- function(fit, outcome, factor_name) {
  specs <- stats::as.formula(paste("~", factor_name))
  if (outcome == "safety") {
    em <- emmeans::emmeans(fit, specs, type = "response")
  } else em <- emmeans::emmeans(fit, specs)
  sm <- as.data.frame(summary(em, infer = c(TRUE, TRUE)))
  estimate_col <- intersect(c("prob", "response", "emmean"), names(sm))[1]
  lower_col <- intersect(c("asymp.LCL", "lower.CL"), names(sm))[1]
  upper_col <- intersect(c("asymp.UCL", "upper.CL"), names(sm))[1]
  data.frame(outcome, factor = factor_name, level = as.character(sm[[factor_name]]),
             estimate = sm[[estimate_col]], SE = sm$SE, df = sm$df %||% NA_real_,
             conf_low = sm[[lower_col]], conf_high = sm[[upper_col]])
}

contrast_for_factor <- function(fit, outcome, factor_name, mode = "main") {
  specs <- stats::as.formula(paste("~", factor_name))
  em <- if (outcome == "safety") emmeans::emmeans(fit, specs, type = "response", regrid = "response") else emmeans::emmeans(fit, specs)
  if (factor_name == "model" && mode == "main") ct <- emmeans::contrast(em, "trt.vs.ctrl", ref = 1, adjust = "dunnett")
  else if (factor_name %in% c("model", "agentic_workflow", "stakeholder_role", "task_domain")) ct <- pairs(em, adjust = "tukey")
  else ct <- pairs(em, adjust = "none")
  sm <- as.data.frame(summary(ct, infer = c(TRUE, TRUE)))
  estimate_col <- intersect(c("estimate", "odds.ratio"), names(sm))[1]
  lower_col <- intersect(c("lower.CL", "asymp.LCL"), names(sm))[1]
  upper_col <- intersect(c("upper.CL", "asymp.UCL"), names(sm))[1]
  data.frame(outcome, factor = factor_name, contrast = sm$contrast, estimate = sm[[estimate_col]],
             SE = sm$SE %||% NA_real_, df = sm$df %||% NA_real_, conf_low = sm[[lower_col]],
             conf_high = sm[[upper_col]], statistic = sm$t.ratio %||% sm$z.ratio %||% NA_real_,
             p_value = sm$p.value, adjustment = attr(ct, "misc")$adjust %||% "none")
}

collect_estimates <- function(fits, factors, contrast_mode = "main") {
  marg <- dplyr::bind_rows(lapply(names(fits), function(o) dplyr::bind_rows(lapply(factors, function(f) emm_for_factor(fits[[o]], o, f)))))
  con <- dplyr::bind_rows(lapply(names(fits), function(o) dplyr::bind_rows(lapply(factors, function(f) contrast_for_factor(fits[[o]], o, f, contrast_mode)))))
  list(marginal = marg, contrasts = con)
}

format_p <- function(p) ifelse(is.na(p), "NA", ifelse(p < .001, "< 0.001", sprintf("%.3f", p)))
