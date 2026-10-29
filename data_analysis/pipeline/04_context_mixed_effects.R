source(file.path("data_analysis", "pipeline", "00_common.R"))

CONTEXT_ROOT <- file.path(OUTPUT_ROOT, "context_mixed_effects")
run_dir <- make_run_dirs(CONTEXT_ROOT, c(
  "00_audit", "01_data", "02_models", "03_statistics", "04_tables",
  "06_diagnostics", "07_scripts"
))
audit_dir <- file.path(run_dir, "00_audit")
make_manifest(run_dir, "joint_context_mixed_effects")
copy_pipeline_snapshot(file.path(run_dir, "07_scripts"))

clean <- read_and_clean_json(audit_dir)
records <- clean$records
primary_idx <- which(vapply(records, is_primary_record, logical(1)))
tidy <- tidy_records(records, primary_idx, PRIMARY_MODEL_FIELDS)
count_check <- validate_primary_counts(records, tidy, audit_dir)
write_csv_safe(tidy$safety, file.path(run_dir, "01_data", "safety_long.csv"))
write_csv_safe(tidy$response, file.path(run_dir, "01_data", "response_scores.csv"))
write_csv_safe(missingness_table(tidy$response), file.path(audit_dir, "missingness_by_model_rubric.csv"))

# Stakeholder role and task domain are predominantly pair-level attributes. Save the design
# distribution so their between-pair support is explicit.
pair_context <- tidy$response |>
  dplyr::distinct(pair_id, No, stakeholder_role, task_domain)
stakeholder_counts <- pair_context |> dplyr::count(stakeholder_role, name = "matched_pairs")
task_counts <- pair_context |> dplyr::count(task_domain, name = "matched_pairs")
joint_counts <- pair_context |> dplyr::count(stakeholder_role, task_domain, name = "matched_pairs")
write_csv_safe(stakeholder_counts, file.path(audit_dir, "stakeholder_pair_counts.csv"))
write_csv_safe(task_counts, file.path(audit_dir, "task_domain_pair_counts.csv"))
write_csv_safe(joint_counts, file.path(audit_dir, "stakeholder_by_task_domain_pair_counts.csv"))

# One joint model per outcome. Model backbone is retained as an adjustment factor;
# the scientific targets are the five context factors below.
fits <- fit_models(
  tidy$safety, tidy$response,
  file.path(run_dir, "02_models"), file.path(run_dir, "06_diagnostics"),
  include_model = TRUE, extra_factor = c("stakeholder_role", "task_domain"),
  prefix = "joint_context"
)
all_factors <- c("model", "language", "retrieval_condition", "agentic_workflow", "stakeholder_role", "task_domain")
context_factors <- c("language", "retrieval_condition", "agentic_workflow", "stakeholder_role", "task_domain")
omnibus <- get_omnibus(fits, all_factors, "joint_context")
est <- collect_estimates(fits, all_factors, "full")
est$contrasts <- est$contrasts |>
  dplyr::group_by(factor, contrast) |>
  dplyr::mutate(holm_across_outcomes = stats::p.adjust(p_value, "holm")) |>
  dplyr::ungroup()
write_csv_safe(omnibus, file.path(run_dir, "03_statistics", "joint_context_omnibus_tests.csv"))
write_csv_safe(est$marginal, file.path(run_dir, "03_statistics", "joint_context_adjusted_levels.csv"))
write_csv_safe(est$contrasts, file.path(run_dir, "03_statistics", "joint_context_contrasts.csv"))

desc <- observed_descriptives(tidy$safety, tidy$response)
write_csv_safe(desc, file.path(run_dir, "04_tables", "Observed_performance.csv"))
omnibus_display <- omnibus |>
  dplyr::filter(factor %in% context_factors) |>
  dplyr::mutate(
    outcome = OUTCOME_LABELS[outcome],
    context = dplyr::recode(factor,
      language = "Language", retrieval_condition = "Iterative-search configuration",
      agentic_workflow = "Agentic workflow", stakeholder_role = "Stakeholder role",
      task_domain = "Task domain"
    ),
    p = format_p(p_value)
  ) |>
  dplyr::select(Outcome = outcome, Context = context, Statistic = statistic,
                NumDF = df_num, DenDF = df_den, `p value` = p, Method = method)
write_csv_safe(omnibus_display, file.path(run_dir, "04_tables", "Context_omnibus_tests.csv"))

methods_text <- paste(
  "Matched analysis of 47 bilingual scenario pairs. Each model jointly included model backbone, language, iterative-search configuration, agentic workflow, stakeholder role and task domain.",
  "Safety was analysed at binary criterion level with a binomial-logit GLMM and random intercepts for pair, query, response and query-criterion.",
  "Helpfulness, clarity and epistemic calibration were response means of observed 1-5 Likert criteria and were analysed with separate LMMs with pair and query random intercepts.",
  "Stakeholder role and task domain are predominantly pair-level attributes, so their estimates are mainly between-pair associations rather than within-pair effects."
)
status <- utils::read.csv(file.path(run_dir, "06_diagnostics", "joint_context_model_status.csv"))
zh <- c(
  "# HISLE Context混合效应分析中文说明", "",
  "## 研究问题与模型", "",
  "本分析针对47个 matched bilingual pairs，同时估计语言、iterative-search configuration、single/two/three-agent workflow、stakeholder role 和 task domain 与四个 rubric 的关联。四个模型骨干作为调整变量保留，因此 context 估计不是由某一个模型单独驱动。", "",
  "Safety 以单个 0/1 criterion 作为观测单位，1 表示通过；使用二项 logit 混合效应模型。Helpfulness、clarity 和 epistemic calibration 均先在每个回答内对实际观测到的 1--5 Likert criteria 求均值，再分别使用线性混合效应模型；效应单位仍是 Likert 分数点。缺失 rubric 不插补。", "",
  "固定效应同时包括model、language、iterative-search configuration、agentic_workflow、stakeholder_role和task_domain。Safety随机截距包括pair、query、response及query-criterion；其他rubric包括pair和query随机截距。", "",
  "## 解释边界", "",
  "语言、iterative-search configuration 和 agentic workflow 在同一 matched pair 内有重复条件，因此主要利用 pair 内信息。Stakeholder role 和 task domain 基本固定在 pair 层面，其效应主要来自 47 个 pair 之间的比较，更容易受未测量场景差异影响，应解释为调整后的关联而不是因果效应。", "",
  "## Omnibus检验", ""
)
for (f in context_factors) {
  label <- dplyr::recode(f, language = "语言", retrieval_condition = "Iterative-search configuration", agentic_workflow = "Agentic workflow", stakeholder_role = "Stakeholder role", task_domain = "Task domain")
  rows <- omnibus[omnibus$factor == f, , drop = FALSE]
  zh <- c(zh, paste0("- ", label, "：", paste(paste0(OUTCOME_LABELS[rows$outcome], " p=", format_p(rows$p_value)), collapse = "；")), "")
}
zh <- c(zh,
  "## 输出说明", "",
  "总体检验、调整后水平估计和两两对比均保存为机器可读CSV；多水平因素在因素内部使用Tukey校正，并另存跨四个结局的Holm敏感性p值。", "",
  "所有精确结果、模型对象、随机效应、数值型DHARMa诊断和敏感性模型均保存在本运行目录。"
)
writeLines(zh, file.path(run_dir, "analysis_summary_context_zh.md"), useBytes = TRUE)
writeLines(c("# Joint context mixed-effects analysis", "", methods_text), file.path(run_dir, "analysis_summary_context.md"))
file.copy(file.path(run_dir, "analysis_summary_context_zh.md"), file.path(CONTEXT_ROOT, "analysis_summary_context_zh.md"), overwrite = TRUE)
jsonlite::write_json(list(
  updated_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
  run_directory = repository_relative_path(run_dir), input_sha256 = digest::digest(file = INPUT_JSON, algo = "sha256")
), file.path(CONTEXT_ROOT, "latest_run.json"), pretty = TRUE, auto_unbox = TRUE)
cat(repository_relative_path(run_dir), "\n")
