# r-mcp/analyze_traces.R
#
# Read the trace.jsonl produced by serve.R and produce a quality
# dashboard. Run periodically (cron, or on demand) to evaluate whether
# the system is actually helping.
#
# Usage:
#   Rscript r-mcp/analyze_traces.R               # text summary to stdout
#   Rscript r-mcp/analyze_traces.R --html out.html  # html dashboard

suppressPackageStartupMessages({
  library(jsonlite)
  library(dplyr)
  library(tidyr)
  library(lubridate)
})

TRACE_LOG <- Sys.getenv(
  "R_MCP_TRACE_LOG",
  file.path(Sys.getenv("HOME"), "r-delegator/r-mcp/trace.jsonl")
)

read_traces <- function(path = TRACE_LOG) {
  if (!file.exists(path)) {
    message("trace log not found: ", path)
    return(tibble::tibble())
  }
  lines <- readLines(path, warn = FALSE)
  if (length(lines) == 0) return(tibble::tibble())
  parsed <- lapply(lines, function(l) {
    tryCatch(jsonlite::fromJSON(l), error = function(e) NULL)
  })
  parsed <- parsed[!vapply(parsed, is.null, logical(1))]
  bind_rows(parsed) |>
    mutate(ts = as_datetime(ts))
}

summary_text <- function(df) {
  if (nrow(df) == 0) return("No traces yet.\n")
  out <- character()
  out <- c(out, paste("=== r-delegator trace summary ==="))
  out <- c(out, paste("traces:", nrow(df),
                      "from", min(df$ts), "to", max(df$ts)))
  out <- c(out, "")
  out <- c(out, "by model:")
  by_model <- df |>
    group_by(model) |>
    summarise(
      n = n(),
      mean_dur = round(mean(duration_sec), 1),
      mean_calls = round(mean(n_tool_calls), 1),
      pct_with_artifact = round(100 * mean(has_artifact), 1)
    ) |>
    arrange(desc(n))
  out <- c(out, capture.output(print(by_model)))
  out <- c(out, "")
  out <- c(out, "tail of recent traces:")
  recent <- df |>
    arrange(desc(ts)) |>
    head(10) |>
    mutate(intent_short = substr(intent, 1, 60)) |>
    select(ts, model, duration_sec, n_tool_calls, has_artifact, intent_short)
  out <- c(out, capture.output(print(recent)))
  paste(out, collapse = "\n")
}

main <- function() {
  args <- commandArgs(trailingOnly = TRUE)
  df <- read_traces()
  if ("--html" %in% args) {
    out_path <- args[which(args == "--html") + 1]
    write_html_dashboard(df, out_path)
    cat("dashboard written to", out_path, "\n")
  } else {
    cat(summary_text(df), "\n")
  }
}

write_html_dashboard <- function(df, path) {
  if (!requireNamespace("ggplot2", quietly = TRUE) ||
      !requireNamespace("htmltools", quietly = TRUE)) {
    stop("html dashboard requires ggplot2 and htmltools")
  }
  if (nrow(df) == 0) {
    writeLines("<html><body><p>No traces yet.</p></body></html>", path)
    return(invisible())
  }

  p_volume <- df |>
    mutate(day = as_date(ts)) |>
    count(day, model) |>
    ggplot2::ggplot(ggplot2::aes(day, n, fill = model)) +
    ggplot2::geom_col() +
    ggplot2::labs(title = "Delegations per day", x = NULL, y = "count") +
    ggplot2::theme_minimal()

  p_dur <- df |>
    ggplot2::ggplot(ggplot2::aes(model, duration_sec)) +
    ggplot2::geom_boxplot() +
    ggplot2::labs(title = "Duration by model", x = NULL, y = "seconds") +
    ggplot2::theme_minimal()

  vol_path <- tempfile(fileext = ".png")
  dur_path <- tempfile(fileext = ".png")
  ggplot2::ggsave(vol_path, p_volume, width = 8, height = 4)
  ggplot2::ggsave(dur_path, p_dur, width = 6, height = 4)

  vol_b64 <- base64enc::base64encode(vol_path)
  dur_b64 <- base64enc::base64encode(dur_path)

  html <- htmltools::tagList(
    htmltools::tags$html(
      htmltools::tags$head(
        htmltools::tags$title("r-delegator traces"),
        htmltools::tags$style(htmltools::HTML("
          body { font-family: system-ui, sans-serif; max-width: 960px; margin: 2em auto; padding: 0 1em; }
          h1 { color: #1f6feb; }
          img { max-width: 100%; }
          pre { background: #f6f8fa; padding: 1em; overflow-x: auto; }
        "))
      ),
      htmltools::tags$body(
        htmltools::tags$h1("r-delegator trace dashboard"),
        htmltools::tags$p("Generated ", as.character(Sys.time())),
        htmltools::tags$h2("Delegations per day"),
        htmltools::tags$img(src = paste0("data:image/png;base64,", vol_b64)),
        htmltools::tags$h2("Duration by model"),
        htmltools::tags$img(src = paste0("data:image/png;base64,", dur_b64)),
        htmltools::tags$h2("Summary"),
        htmltools::tags$pre(summary_text(df))
      )
    )
  )
  htmltools::save_html(html, path)
}

if (!interactive() && sys.nframe() == 0) main()
