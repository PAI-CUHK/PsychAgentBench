# WideSearch transfer figure from the staged six-condition summary.

args <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args, value = TRUE)
script_dir <- if (length(file_arg)) {
  dirname(normalizePath(sub("^--file=", "", file_arg[[1]]), winslash = "/"))
} else {
  normalizePath(file.path(getwd(), "visualization", "supplementary"),
                winslash = "/", mustWork = TRUE)
}
project_root <- normalizePath(file.path(script_dir, "..", ".."),
                              winslash = "/", mustWork = TRUE)
local_library <- file.path(project_root, "data_analysis", "R_library")
if (dir.exists(local_library)) .libPaths(c(local_library, .libPaths()))
required <- c("ragg", "svglite")
missing <- required[!vapply(required, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing)) stop("Missing R package(s): ", paste(missing, collapse = ", "))

source_path <- Sys.getenv(
  "HISLE_WIDESEARCH_SUMMARY",
  unset = file.path(
    project_root, "data_analysis", "data_prepare", "widesearch_transfer",
    "widesearch_evaluation_summary.csv"
  )
)
artifact_dir <- file.path(
  project_root, "visualization", "artifacts", "supplementary", "widesearch"
)
output_dir <- Sys.getenv(
  "HISLE_SUPP_FIGURE_OUTPUT_DIR",
  unset = file.path(artifact_dir, "figures")
)
dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)
dir.create(artifact_dir, recursive = TRUE, showWarnings = FALSE)

font_scale <- suppressWarnings(as.numeric(Sys.getenv(
  "HISLE_FONT_SCALE", unset = "1.25"
)))
if (!is.finite(font_scale) || font_scale <= 0) stop("Invalid HISLE_FONT_SCALE")

raw <- utils::read.csv(source_path, stringsAsFactors = FALSE)
required_columns <- c("file", "n", "success_rate", "row_f1", "item_f1")
if (!all(required_columns %in% names(raw))) {
  stop("WideSearch summary is missing: ",
       paste(setdiff(required_columns, names(raw)), collapse = ", "))
}

spec <- data.frame(
  agentic_workflow = rep(c("single_agent", "two_agent", "three_agent"), each = 2),
  file = c(
    "single_without.jsonl", "single_with.jsonl",
    "two_without.jsonl", "two_with.jsonl",
    "three_without.jsonl", "three_with.jsonl"
  ),
  retrieval_condition = rep(c("baseline", "state_informed"), 3),
  stringsAsFactors = FALSE
)
if (!setequal(raw$file, spec$file) || any(raw$n != 200L)) {
  stop("WideSearch must contain the six expected conditions with n=200 each.")
}
data <- merge(spec, raw, by = "file", all.x = TRUE, sort = FALSE)
data <- data[match(spec$file, data$file), , drop = FALSE]
data$model <- "GPT-5-mini"
data$agentic_workflow_label <- c(
  single_agent = "Single agent", two_agent = "Two agents", three_agent = "Three agents"
)[data$agentic_workflow]
data$retrieval_condition_label <- c(
  baseline = "Baseline", state_informed = "State-informed"
)[data$retrieval_condition]
data$success_rate_pct <- 100 * data$success_rate
data$row_f1_pct <- 100 * data$row_f1
data$item_f1_pct <- 100 * data$item_f1
values <- data[c(
  "agentic_workflow", "agentic_workflow_label", "model", "retrieval_condition",
  "retrieval_condition_label", "n",
  "success_rate_pct", "row_f1_pct", "item_f1_pct", "file"
)]
names(values)[names(values) == "file"] <- "source_file"
utils::write.csv(
  values,
  file.path(artifact_dir, "WideSearch_Table2_style_values.csv"),
  row.names = FALSE
)

draw_widesearch <- function() {
  grid::grid.newpage()
  left <- 0.055
  right <- 0.975
  widths <- c(0.26, 0.19, 0.19, 0.18, 0.18) * (right - left)
  edges <- c(left, left + cumsum(widths))
  centres <- (edges[-length(edges)] + edges[-1]) / 2
  header_top <- 0.945
  header_height <- 0.105
  group_height <- 0.070
  data_height <- 0.080
  y <- header_top - header_height

  grid::grid.rect(
    x = (left + right) / 2, y = y + header_height / 2,
    width = right - left, height = header_height,
    gp = grid::gpar(fill = "white", col = NA)
  )
  grid::grid.lines(c(left, right), c(header_top, header_top),
                   gp = grid::gpar(lwd = 1.6))
  grid::grid.lines(c(left, right), c(y, y), gp = grid::gpar(lwd = 0.9))
  headers <- c(
    "Model / system", "Retrieval condition", "Success rate (%)",
    "Row F1 score (%)", "Item F1 score (%)"
  )
  for (column in seq_along(headers)) {
    grid::grid.text(
      headers[[column]],
      x = if (column == 1L) edges[[1]] + 0.010 else centres[[column]],
      y = y + header_height / 2,
      just = if (column == 1L) "left" else "centre",
      gp = grid::gpar(
        fontfamily = "Helvetica", fontface = "bold",
        fontsize = 9.2 * font_scale
      )
    )
  }

  group_names <- c("single_agent", "two_agent", "three_agent")
  for (group_index in seq_along(group_names)) {
    group <- group_names[[group_index]]
    group_data <- values[values$agentic_workflow == group, , drop = FALSE]
    y <- y - group_height
    grid::grid.rect(
      x = (left + right) / 2, y = y + group_height / 2,
      width = right - left, height = group_height,
      gp = grid::gpar(fill = "#E8E8E8", col = NA)
    )
    grid::grid.text(
      group_data$agentic_workflow_label[[1]], x = left + 0.010, y = y + group_height / 2, just = "left",
      gp = grid::gpar(
        fontfamily = "Helvetica", fontface = "bold",
        fontsize = 9.5 * font_scale
      )
    )

    for (row_index in seq_len(nrow(group_data))) {
      y <- y - data_height
      fill <- if (row_index %% 2L == 1L) "white" else "#F7F7F7"
      grid::grid.rect(
        x = (left + right) / 2, y = y + data_height / 2,
        width = right - left, height = data_height,
        gp = grid::gpar(fill = fill, col = NA)
      )
      row <- group_data[row_index, , drop = FALSE]
      displayed <- c(
        row$model,
        row$retrieval_condition_label,
        sprintf("%.2f", row$success_rate_pct),
        sprintf("%.2f", row$row_f1_pct),
        sprintf("%.2f", row$item_f1_pct)
      )
      for (column in seq_along(displayed)) {
        grid::grid.text(
          displayed[[column]],
          x = if (column == 1L) edges[[1]] + 0.010 else centres[[column]],
          y = y + data_height / 2,
          just = if (column == 1L) "left" else "centre",
          gp = grid::gpar(
            fontfamily = "Helvetica", fontsize = 9.0 * font_scale
          )
        )
      }
    }
    if (group_index < length(group_names)) {
      grid::grid.lines(c(left, right), c(y, y),
                       gp = grid::gpar(col = "#B5B5B5", lwd = 0.55))
    }
  }
  grid::grid.lines(c(left, right), c(y, y), gp = grid::gpar(lwd = 1.6))
  grid::grid.text(
    "All metrics are percentages; n=200 tasks per condition. Each cell reports one observed value.",
    x = left, y = y - 0.050, just = c("left", "top"),
    gp = grid::gpar(
      fontfamily = "Helvetica", fontsize = 8.0 * font_scale,
      col = "#333333"
    )
  )
}

stem <- file.path(output_dir, "WideSearch_Table2_style_results")
width <- 11.5
height <- 5.9

grDevices::pdf(paste0(stem, ".pdf"), width = width, height = height,
               family = "Helvetica", useDingbats = FALSE, bg = "white")
draw_widesearch()
grDevices::dev.off()

svglite::svglite(paste0(stem, ".svg"), width = width, height = height,
                 bg = "white")
draw_widesearch()
grDevices::dev.off()

ragg::agg_png(paste0(stem, ".png"), width = width, height = height,
              units = "in", res = 300, background = "white")
draw_widesearch()
grDevices::dev.off()

ragg::agg_tiff(paste0(stem, ".tiff"), width = width, height = height,
               units = "in", res = 600, compression = "lzw",
               background = "white")
draw_widesearch()
grDevices::dev.off()

message("WideSearch figure written to: ", output_dir)
