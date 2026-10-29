required_packages <- c(
  "jsonlite", "digest", "dplyr", "tidyr", "purrr", "glmmTMB", "lme4",
  "lmerTest", "emmeans", "pbkrtest", "broom.mixed", "DHARMa",
  "performance"
)

missing_packages <- required_packages[
  !vapply(required_packages, requireNamespace, logical(1), quietly = TRUE)
]
if (length(missing_packages)) {
  install.packages(missing_packages, repos = "https://cloud.r-project.org")
}
