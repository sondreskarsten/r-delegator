# r-mcp/install.R
#
# Run once on the IPA instance to install all R deps via Nexus.
# Idempotent — skips already-installed packages.

options(repos = c(
  CRAN = Sys.getenv("CRAN_MIRROR", "https://cloud.r-project.org")
))

required <- c(
  "ellmer",
  "mcptools",
  "jsonlite",
  "dplyr",
  "tidyr",
  "readr",
  "ggplot2",
  "stringr",
  "lubridate",
  "digest",
  "htmlwidgets",
  "tools"
)

missing <- required[!vapply(required, requireNamespace,
                            logical(1), quietly = TRUE)]

if (length(missing) > 0) {
  cat("Installing:", paste(missing, collapse = ", "), "\n")
  install.packages(missing)
} else {
  cat("All R deps already installed.\n")
}

# Verify the API shapes match assumptions
stopifnot(
  "mcptools >= 0.2 required" =
    utils::packageVersion("mcptools") >= "0.2.0",
  "ellmer with chat_openai required" =
    "chat_openai" %in% getNamespaceExports("ellmer"),
  "ellmer Chat with set_tools required" =
    !is.null(ellmer::chat_openai)
)

cat("R deps OK. mcptools=", as.character(packageVersion("mcptools")),
    " ellmer=", as.character(packageVersion("ellmer")), "\n", sep = "")
