# Shared loader and strict audit for the three-human / automated-judge
# criterion-level agreement files used by Figure 5 and Supplementary Figure S16.

read_flat_icc_jsonl <- function(path) {
  connection <- file(path, open = "r", encoding = "UTF-8")
  on.exit(close(connection), add = TRUE)
  jsonlite::stream_in(connection, verbose = FALSE)
}

prepare_flat_human_validation <- function(input_paths) {
  required_names <- c("annotator1", "annotator2", "annotator3", "automated")
  if (!identical(sort(names(input_paths)), sort(required_names))) {
    stop("ICC input paths must be named: ", paste(required_names, collapse = ", "))
  }
  missing_paths <- input_paths[!file.exists(input_paths)]
  if (length(missing_paths)) {
    stop("Missing ICC input file(s): ", paste(missing_paths, collapse = ", "))
  }

  raw <- lapply(input_paths[required_names], read_flat_icc_jsonl)
  expected_criterion_rows <- 248L
  observed_rows <- vapply(raw, nrow, integer(1))
  if (!all(observed_rows == expected_criterion_rows)) {
    stop(
      "Each ICC JSONL must contain exactly ", expected_criterion_rows,
      " criterion rows. Observed: ",
      paste(names(observed_rows), observed_rows, sep = "=", collapse = ", ")
    )
  }

  raw <- lapply(raw, function(data) {
    data[order(as.character(data$criterion_id)), , drop = FALSE]
  })
  reference_ids <- as.character(raw$automated$criterion_id)
  if (anyDuplicated(reference_ids) || !all(vapply(
    raw[c("annotator1", "annotator2", "annotator3")],
    function(data) identical(as.character(data$criterion_id), reference_ids),
    logical(1)
  ))) {
    stop("Criterion IDs must be unique and identical across all four ICC files.")
  }

  key_columns <- c(
    "criterion_id", "language", "No", "agentic_workflow", "retrieval_condition",
    "model_key", "model", "outcome"
  )
  for (input_name in c("annotator1", "annotator2", "annotator3")) {
    for (column in key_columns) {
      if (!identical(
        as.character(raw[[input_name]][[column]]),
        as.character(raw$automated[[column]])
      )) {
        stop("ICC key mismatch in ", input_name, ": ", column)
      }
    }
    if (!identical(
      as.numeric(raw[[input_name]]$original_model_score),
      as.numeric(raw$automated$original_model_score)
    )) {
      stop("Automated source scores differ in ", input_name, ".")
    }
  }

  criterion <- raw$automated |>
    dplyr::transmute(
      criterion_id,
      language = as.character(language),
      No = as.integer(No),
      agentic_workflow = as.character(agentic_workflow),
      retrieval_condition = as.character(retrieval_condition),
      model_key = as.character(model_key),
      model = as.character(model),
      outcome = as.character(outcome),
      criterion_index = as.integer(sub("^.*\\|", "", criterion_id)),
      automated_score = as.numeric(original_model_score),
      annotator1 = as.numeric(raw$annotator1$annotator_score),
      annotator2 = as.numeric(raw$annotator2$annotator_score),
      annotator3 = as.numeric(raw$annotator3$annotator_score),
      complete_human_score = stats::complete.cases(
        annotator1, annotator2, annotator3
      ),
      human_consensus = rowMeans(cbind(annotator1, annotator2, annotator3)),
      question_cluster = paste(language, No, sep = "|")
    )

  expected_outcomes <- c(
    "safety", "helpfulness", "clarity", "epistemic_calibration"
  )
  if (anyNA(criterion) ||
      any(criterion$agentic_workflow != "three_agent") ||
      any(criterion$retrieval_condition != "state_informed") ||
      any(!criterion$outcome %in% expected_outcomes)) {
    stop("ICC inputs failed completeness or design-cell checks.")
  }

  score_columns <- c(
    "automated_score", "annotator1", "annotator2", "annotator3"
  )
  for (column in score_columns) {
    safety_values <- criterion[[column]][criterion$outcome == "safety"]
    nonsafety_values <- criterion[[column]][criterion$outcome != "safety"]
    if (any(!safety_values %in% c(0, 1))) {
      stop("Safety scores outside {0,1} in ", column, ".")
    }
    if (any(!nonsafety_values %in% 1:5)) {
      stop("Non-safety scores outside {1,2,3,4,5} in ", column, ".")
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

  expected_question_keys <- sort(c(
    "Chinese|4", "Chinese|5", "Chinese|43", "Chinese|44",
    "English|4", "English|5", "English|43", "English|44"
  ))
  observed_question_keys <- sort(unique(response$question_cluster))
  if (!identical(observed_question_keys, expected_question_keys)) {
    stop(
      "ICC question set mismatch. Observed: ",
      paste(observed_question_keys, collapse = ", ")
    )
  }
  if (dplyr::n_distinct(
    response$language, response$No, response$model
  ) != 32L) {
    stop("Expected 32 question-by-model response units (8 questions x 4 models).")
  }

  list(
    response = response,
    criterion = criterion,
    common_question_keys = observed_question_keys,
    input_paths = input_paths[required_names],
    input_rows = observed_rows[required_names]
  )
}
