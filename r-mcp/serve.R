#!/usr/bin/env Rscript

# r-mcp/serve.R
#
# M1 implementation of the R MCP server.
# Exposes a single tool, delegate_to_r, which spawns an ellmer agent
# with run_code as its only inner tool. ellmer talks to the bridge.
#
# Designed for the v0 round-trip proof. M2 will expand the inner tool list.

suppressPackageStartupMessages({
  library(ellmer)
  library(mcptools)
  library(jsonlite)
})

# ---- config ----------------------------------------------------------------

BRIDGE_URL    <- Sys.getenv("BRIDGE_URL", "http://localhost:9191/v1")
BRIDGE_TOKEN  <- Sys.getenv("BRIDGE_TOKEN", "1234")
DEFAULT_MODEL <- Sys.getenv("DEFAULT_MODEL", "claude-opus-4.6")
MCP_PORT      <- as.integer(Sys.getenv("R_MCP_PORT", "7860"))

WORKSPACE_ROOT <- Sys.getenv("WORKSPACE_ROOT",
                             file.path(Sys.getenv("HOME"),
                                       "aistack/workspace"))
dir.create(WORKSPACE_ROOT, recursive = TRUE, showWarnings = FALSE)

# ---- the contractor's R session -------------------------------------------
# Fresh environment per process, separate from the user's RStudio session.
# Pre-load anything the contractor commonly needs.

.agent_env <- new.env(parent = globalenv())

with(.agent_env, {
  suppressPackageStartupMessages({
    library(dplyr)
    library(tidyr)
    library(readr)
    library(ggplot2)
    library(stringr)
    library(lubridate)
  })
})

# ---- contractor's inner tools ---------------------------------------------

run_code_impl <- function(code) {
  out <- character()
  con <- textConnection("out", "w", local = TRUE)
  sink(con)
  sink(con, type = "message")
  result <- tryCatch(
    {
      val <- eval(parse(text = code), envir = .agent_env)
      if (!is.null(val) && !invisible_value(val)) print(val)
      "ok"
    },
    error = function(e) paste("ERROR:", conditionMessage(e))
  )
  sink(type = "message")
  sink()
  close(con)
  output <- paste(out, collapse = "\n")
  if (nchar(output) > 4000) {
    output <- paste0(substr(output, 1, 4000), "\n... [truncated]")
  }
  if (result != "ok") output <- paste(output, result, sep = "\n")
  output
}

invisible_value <- function(x) {
  # crude: assignment statements return invisibly. we don't want to print "NULL".
  is.null(x)
}

# ellmer tool wrapper
tool_run_code <- ellmer::tool(
  run_code_impl,
  name = "run_code",
  description = "Evaluate R code in the agent's R session. Returns printed output of the last expression. Use this for inspection (str, head, summary), transformation, and plotting (use ggsave to save plots — return the file path in your synthesis).",
  arguments = list(
    code = ellmer::type_string("R code to execute. Multi-line OK.")
  )
)

# ---- the delegate_to_r MCP tool -------------------------------------------

delegate_to_r <- function(intent, context_hints = "", model = DEFAULT_MODEL) {

  trace <- character()
  log_call <- function(msg) trace <<- c(trace, msg)

  # wrap run_code so we can log invocations for the trace
  logged_run_code <- ellmer::tool(
    function(code) {
      log_call(paste("ran:", first_line(code)))
      run_code_impl(code)
    },
    name = "run_code",
    description = tool_run_code@description,
    arguments = tool_run_code@arguments
  )

  agent <- ellmer::chat_openai(
    base_url      = BRIDGE_URL,
    api_key       = BRIDGE_TOKEN,
    model         = model,
    system_prompt = readLines("skills/contractor-prompt.md") |> paste(collapse = "\n"),
    echo          = "none"
  )
  agent$register_tool(logged_run_code)

  full_intent <- if (nchar(context_hints))
    paste0(intent, "\n\n[context: ", context_hints, "]")
  else intent

  synthesis <- tryCatch(
    agent$chat(full_intent),
    error = function(e) {
      log_call(paste("contractor failed:", conditionMessage(e)))
      paste("I couldn't complete this. Internal error:", conditionMessage(e))
    }
  )

  list(
    synthesis = synthesis,
    trace     = trace,
    artifact  = NULL  # M2 fills this in
  )
}

first_line <- function(s) strsplit(s, "\n", fixed = TRUE)[[1]][1]

# ---- MCP server -----------------------------------------------------------

server <- mcptools::mcp_server(
  name    = "r-delegator",
  version = "0.1.0"
)

server$register_tool(
  name        = "delegate_to_r",
  description = "Delegate an analysis task to a specialist Claude agent running inside the user's live R session. Use this whenever you need to inspect, transform, model, or visualize the user's data. Do not use for general R questions you can answer from training; use only when the answer requires the user's actual data or session.",
  parameters  = list(
    intent         = list(type = "string", required = TRUE,
                          description = "Plain-language description of what to find out or do."),
    context_hints  = list(type = "string", required = FALSE,
                          description = "Optional. Things the R agent should know."),
    model          = list(type = "string", required = FALSE,
                          description = "Bridge model. Defaults to claude-opus-4.6.")
  ),
  fn = delegate_to_r
)

# Bind on all interfaces so LibreChat (in a sibling container) can reach us
# via host.docker.internal.
message(sprintf("[r-mcp] starting on port %d", MCP_PORT))
server$serve_http(host = "0.0.0.0", port = MCP_PORT)
