source(file.path("data_analysis", "requirements.R"))

visualization_packages <- c(
  "ggplot2", "ragg", "svglite", "gridExtra", "cowplot", "scales"
)

missing_packages <- visualization_packages[
  !vapply(visualization_packages, requireNamespace, logical(1), quietly = TRUE)
]
if (length(missing_packages)) {
  install.packages(missing_packages, repos = "https://cloud.r-project.org")
}
