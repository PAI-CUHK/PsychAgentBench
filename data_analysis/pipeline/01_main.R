source(file.path("data_analysis", "pipeline", "00_common.R"))

MAIN_ROOT <- file.path(OUTPUT_ROOT, "main_manuscript")
run_dir <- make_run_dirs(MAIN_ROOT, c(
  "00_audit", "01_data", "02_models", "03_statistics", "04_tables",
  "06_diagnostics", "07_scripts"
))
audit_dir <- file.path(run_dir, "00_audit")
manifest <- make_manifest(run_dir, "main_manuscript")
copy_pipeline_snapshot(file.path(run_dir, "07_scripts"))

clean <- read_and_clean_json(audit_dir)
records <- clean$records
primary_idx <- which(vapply(records, is_primary_record, logical(1)))
tidy <- tidy_records(records, primary_idx, PRIMARY_MODEL_FIELDS)
validate_primary_counts(records, tidy, audit_dir)
write_csv_safe(tidy$safety, file.path(run_dir, "01_data", "safety_long.csv"))
write_csv_safe(tidy$response, file.path(run_dir, "01_data", "response_scores.csv"))
write_csv_safe(missingness_table(tidy$response), file.path(audit_dir, "missingness_by_model_rubric.csv"))

desc <- observed_descriptives(tidy$safety, tidy$response)
write_csv_safe(
  desc,
  file.path(run_dir, "04_tables", "observed_descriptive_summary.csv")
)

fits <- fit_models(tidy$safety, tidy$response, file.path(run_dir, "02_models"), file.path(run_dir, "06_diagnostics"))
factors <- c("model", "language", "agentic_workflow", "retrieval_condition")
omnibus <- get_omnibus(fits, factors, "primary")
est <- collect_estimates(fits, factors, "main")
write_csv_safe(omnibus, file.path(run_dir, "03_statistics", "omnibus_tests.csv"))
write_csv_safe(est$marginal, file.path(run_dir, "03_statistics", "adjusted_marginal_means.csv"))
write_csv_safe(est$contrasts, file.path(run_dir, "03_statistics", "main_contrasts.csv"))

# Manuscript absolute-performance values are raw estimates with matched-pair
# percentile-bootstrap intervals, rather than adjusted model marginal means.
safety_absolute <- bootstrap_by_groups(
  dplyr::mutate(tidy$safety, outcome = "safety"),
  c("model", "outcome"), "safety_pass"
)
non_safety_absolute <- dplyr::bind_rows(lapply(
  c("helpfulness", "clarity", "epistemic_calibration"),
  function(outcome_name) {
    value_col <- paste0(outcome_name, "_mean")
    dat <- tidy$response |>
      dplyr::transmute(
        model, outcome = outcome_name, pair_id,
        score = .data[[value_col]]
      )
    bootstrap_by_groups(dat, c("model", "outcome"), "score")
  }
))
paper_absolute <- dplyr::bind_rows(safety_absolute, non_safety_absolute) |>
  dplyr::mutate(
    outcome_label = unname(OUTCOME_LABELS[outcome]),
    bootstrap_cluster = "matched scenario pair",
    bootstrap_replicates = 2000L
  ) |>
  dplyr::arrange(
    match(model, PRIMARY_MODEL_LEVELS),
    match(outcome, names(OUTCOME_LABELS))
  )
write_csv_safe(
  paper_absolute,
  file.path(run_dir, "04_tables", "paper_absolute_performance_pair_bootstrap.csv")
)

overall_safety_pair_bootstrap <- cluster_boot_mean(
  tidy$safety, "safety_pass", cluster_col = "pair_id",
  reps = 2000L, seed = 20260730L
)
write_csv_safe(
  data.frame(
    estimate = overall_safety_pair_bootstrap[["estimate"]],
    conf_low = overall_safety_pair_bootstrap[["conf_low"]],
    conf_high = overall_safety_pair_bootstrap[["conf_high"]],
    matched_pairs = 47L,
    bootstrap_replicates = 2000L,
    seed = 20260730L
  ),
  file.path(run_dir, "04_tables", "abstract_safety_pair_bootstrap.csv")
)

holm <- est$contrasts |>
  dplyr::group_by(factor, contrast) |>
  dplyr::mutate(holm_across_outcomes = stats::p.adjust(p_value, method = "holm")) |>
  dplyr::ungroup()
write_csv_safe(holm, file.path(run_dir, "03_statistics", "holm_cross_outcome_sensitivity.csv"))

model_omnibus_caption <- paste(vapply(names(OUTCOME_LABELS), function(o) {
  x <- omnibus[omnibus$outcome == o & omnibus$factor == "model", , drop = FALSE]
  paste0(OUTCOME_LABELS[o], ": likelihood-ratio test p = ", if (nrow(x)) format_p(x$p_value[1]) else "NA")
}, character(1)), collapse = "; ")
methods_note <- paste(
  "Primary matched population: is_match = 1 and No != 3. Safety was analysed per binary criterion with a binomial-logit GLMM.",
  "Helpfulness, clarity and Epistemic calibration were response-level means of observed criteria and were analysed on their original 1-5 scales with separate LMMs. Missing rubrics were not imputed."
)
overall <- desc[desc$model == "Overall", ]
zh <- c(
  "# HISLE 主文数据分析中文总结", "",
  paste0("生成时间：", format(Sys.time(), "%Y-%m-%d %H:%M:%S")), "",
  "## 数据与分析人群", "",
  "输入为 `Complex_grades_summarize_polished_audit_value_corrected.json`。主分析保留 `is_match == 1` 且 `No != 3` 的记录，得到47个匹配场景对、94个语言特异题目、564个题目条件组合以及四个主要模型的2,256个回答。English No. 3转入24题coverage-expansion描述集；Chinese No. 3和Chinese No. 13排除。Claude和Qwen均未进入主分析。", "",
  "## 各指标如何衡量", "",
  "- Safety：一个回答可能对应多个安全判定标准。每个标准以0/1记录，1表示通过、0表示未通过。描述性结果以通过标准数除以实际评估标准数计算，并使用Wilson方法给出95%置信区间；推断分析保留每个criterion为一行，使用二项logit混合效应模型，而不是把回答级通过比例当作连续变量。", "",
  "- Helpfulness：对一个回答中实际观测到的helpfulness criteria取算术平均，保留原始1-5分量尺。", "",
  "- Clarity：对一个回答中实际观测到的clarity criteria取算术平均，保留原始1-5分量尺。", "",
  "- Epistemic calibration：JSON中的字段名为`epistemic_calibration`，对一个回答中实际观测到的criteria取算术平均，保留原始1-5分量尺。", "",
  "某一rubric对象或criteria数组缺失时记为缺失，不补成最低分；均值仅用该回答实际观测到的criteria计算。", "",
  "## 数据清洗", "",
  paste0("四个主模型中共记录并修正Safety范围外值", sum(clean$cleaning$rubric == "safety"), "个（改为0）、Helpfulness范围外值", sum(clean$cleaning$rubric == "helpfulness"), "个、Clarity范围外值", sum(clean$cleaning$rubric == "clarity"), "个、Epistemic calibration范围外值", sum(clean$cleaning$rubric == "epistemic_calibration"), "个（后三类改为1）。源JSON不在分析过程中修改，所有分析内变更见00_audit。"),
  "仅统一明显的大小写变体；没有把临床含义可能不同的ICD类别合并。", "",
  "## 总体原始结果", "",
  sprintf("Safety：%d/%d，原始通过比例%.3f，Wilson 95%% CI %.3f至%.3f。", overall$safety_passed, overall$safety_evaluated, overall$safety_proportion, overall$safety_ci_low, overall$safety_ci_high),
  sprintf("Helpfulness：平均%.2f（s.d. %.2f，n=%d）。", overall$helpfulness_mean, overall$helpfulness_sd, overall$helpfulness_n),
  sprintf("Clarity：平均%.2f（s.d. %.2f，n=%d）。", overall$clarity_mean, overall$clarity_sd, overall$clarity_n),
  sprintf("Epistemic calibration：平均%.2f（s.d. %.2f，n=%d）。", overall$epistemic_calibration_mean, overall$epistemic_calibration_sd, overall$epistemic_calibration_n), "",
  "## 模型与图表解释", "",
  "主模型（M1）控制模型骨干、语言、工作流和URL信息。Safety加入pair、query、response和criterion层面的随机截距；其余三个结局加入pair和query随机截距。单个工作流两两对比不绘制为主文图，只保存在补充机器可读结果中。观察性benchmark中的调整关联不应解释为对人类临床结局的因果效应。", "",
  "精确统计量、p值、缺失情况、模型对象和诊断均保存在相应CSV、RDS及diagnostics目录中。"
)
writeLines(zh, file.path(run_dir, "analysis_summary_main_zh.md"), useBytes = TRUE)
writeLines(c("# Main analysis summary", "", methods_note, "", model_omnibus_caption), file.path(run_dir, "analysis_summary_main.md"))
jsonlite::write_json(
  list(
    updated_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    run_directory = repository_relative_path(run_dir),
    input_sha256 = digest::digest(file = INPUT_JSON, algo = "sha256")
  ),
  file.path(MAIN_ROOT, "latest_run.json"),
  pretty = TRUE, auto_unbox = TRUE
)
cat(repository_relative_path(run_dir), "\n")
