args <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args, value = TRUE)
script_dir <- if (length(file_arg)) {
  dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/"))
} else {
  normalizePath(
    file.path(getwd(), "visualization", "supplementary"),
    winslash = "/", mustWork = TRUE
  )
}

data_visualize_dir <- normalizePath(
  file.path(script_dir, ".."), winslash = "/", mustWork = TRUE
)
project_root <- normalizePath(
  file.path(data_visualize_dir, ".."), winslash = "/", mustWork = TRUE
)
attachment_root <- normalizePath(
  file.path(project_root, "datasets", "attachment"),
  winslash = "/", mustWork = TRUE
)
artifact_dir <- file.path(data_visualize_dir, "artifacts", "supplementary")
source_dir <- file.path(artifact_dir, "source_data")
dir.create(source_dir, recursive = TRUE, showWarnings = FALSE)

pair_mapping_path <- file.path(source_dir, "s14_pair_id_mapping.csv")
if (!file.exists(pair_mapping_path)) {
  stop("Run make_s14_leave_one_pair_out.R before building the attachment mapping.")
}
pair_mapping <- utils::read.csv(pair_mapping_path, stringsAsFactors = FALSE)

attachment_type <- function(extension) {
  if (extension %in% c("png", "jpg", "jpeg")) return("Image")
  if (extension == "pdf") return("PDF document")
  if (extension %in% c("m4a", "mp3", "wav")) return("Audio")
  if (extension %in% c("mp4", "mov")) return("Video")
  "Other"
}

language_dirs <- c(English = "en", Chinese = "cn")
rows <- list()
idx <- 0L
for (language in names(language_dirs)) {
  language_dir <- file.path(attachment_root, language_dirs[[language]])
  files <- list.files(language_dir, full.names = TRUE, all.files = FALSE)
  stems <- suppressWarnings(as.numeric(tools::file_path_sans_ext(basename(files))))
  for (pair_id in pair_mapping$pair_id) {
    matches <- files[!is.na(stems) & stems == pair_id]
    if (length(matches) != 1L) {
      stop(
        "Expected one ", language, " attachment for pair ", pair_id,
        "; found ", length(matches)
      )
    }
    extension <- tolower(tools::file_ext(matches))
    idx <- idx + 1L
    rows[[idx]] <- data.frame(
      pair_id = pair_id,
      pair_display = pair_mapping$omitted_pair_display[
        pair_mapping$pair_id == pair_id
      ],
      language = language,
      attachment_file = basename(matches),
      extension = extension,
      attachment_type = attachment_type(extension),
      relative_path = file.path(
        "datasets", "attachment", language_dirs[[language]], basename(matches)
      )
    )
  }
}

attachment_mapping <- dplyr::bind_rows(rows) |>
  dplyr::arrange(pair_display, language)
if (nrow(attachment_mapping) != 47L * 2L) {
  stop("Expected 94 attachment records; found ", nrow(attachment_mapping))
}
utils::write.csv(
  attachment_mapping,
  file.path(source_dir, "s15_attachment_mapping.csv"),
  row.names = FALSE, na = ""
)

message("S15 attachment mapping is in: ", source_dir)
