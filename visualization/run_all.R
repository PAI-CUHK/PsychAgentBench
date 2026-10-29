args <- commandArgs(trailingOnly = TRUE)
project <- if (length(args)) args[[1]] else getwd()
project <- normalizePath(project, winslash = "/", mustWork = TRUE)
setwd(project)

run_script <- function(path, label) {
  status <- system2("Rscript", path)
  if (status != 0) stop(label, " failed with exit status ", status, ".")
}

visualization_root <- file.path("visualization")
supplementary_root <- file.path(visualization_root, "supplementary")

run_script(
  file.path(visualization_root, "make_nature_figures_full_real.R"),
  "Main Figures 2--4"
)
run_script(
  file.path(visualization_root, "make_fig5_variants_measurement.R"),
  "Main Figure 5"
)
run_script(
  file.path(supplementary_root, "make_s01_s06_figures.R"),
  "Supplementary Figures S1--S6"
)
# S15 consumes the sequential pair mapping produced during the leave-one-pair-out
# analysis and the attachment-modality mapping derived immediately afterwards.
run_script(
  file.path(supplementary_root, "make_s14_leave_one_pair_out.R"),
  "Supplementary Figure S14"
)
run_script(
  file.path(supplementary_root, "make_s15_attachment_mapping.R"),
  "Supplementary attachment mapping"
)
run_script(
  file.path(supplementary_root, "make_s07_s13_s15_figures.R"),
  "Supplementary Figures S7--S13 and S15"
)
run_script(
  file.path(supplementary_root, "make_s16_human_validation.R"),
  "Supplementary Figure S16"
)
run_script(
  file.path(supplementary_root, "make_widesearch_transfer_figure.R"),
  "WideSearch contextualization figure"
)

cat("All manuscript visualizations completed.\n")
