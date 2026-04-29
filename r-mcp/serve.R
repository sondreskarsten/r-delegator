#!/usr/bin/env Rscript

# r-mcp/serve.R
#
# R MCP server using posit-dev/mcptools (CRAN, 0.2.x).
# Stdio transport (the package's only transport in v0.2.x).
# LibreChat spawns this as a subprocess; see libchat/librechat.yaml.
#
# Architecture:
#   - This script blocks the R process when mcp_server() is called.
#   - It exposes a single tool, delegate_to_r, to MCP clients.
#   - The tool spawns a fresh ellmer chat with inner tools that operate
#     on a long-lived .agent_env.
#   - .agent_env is initialized at process start with common packages and
#     (optionally) sourced data via R_MCP_BOOTSTRAP env var.
#
# v0.2.x of mcptools blocks unless MCPTOOLS_CAN_BLOCK_PROCESS=true is set.
# The startup script sets this env var.

suppressPackageStartupMessages({
  library(ellmer)
  library(mcptools)
  library(jsonlite)
})

# ---- config from env ------------------------------------------------------

BRIDGE_URL    <- Sys.getenv("BRIDGE_URL", "http://localhost:9191/v1")
BRIDGE_TOKEN  <- Sys.getenv("BRIDGE_TOKEN", "1234")
DEFAULT_MODEL <- Sys.getenv("DEFAULT_MODEL", "claude-opus-4.6")

WORKSPACE_ROOT <- Sys.getenv("WORKSPACE_ROOT",
                             file.path(Sys.getenv("HOME"),
                                       "aistack/workspace"))
SKILLS_DIR     <- Sys.getenv("SKILLS_DIR",
                             file.path(Sys.getenv("HOME"),
                                       "r-delegator/skills"))
LOG_PATH       <- Sys.getenv("R_MCP_LOG",
                             file.path(Sys.getenv("HOME"),
                                       "r-delegator/r-mcp/serve.log"))
TRACE_LOG      <- Sys.getenv("R_MCP_TRACE_LOG",
                             file.path(Sys.getenv("HOME"),
                                       "r-delegator/r-mcp/trace.jsonl"))

dir.create(WORKSPACE_ROOT, recursive = TRUE, showWarnings = FALSE)
dir.create(dirname(LOG_PATH), recursive = TRUE, showWarnings = FALSE)

log_msg <- function(...) {
  cat(format(Sys.time(), "%FT%T"), " ", ..., "\n", sep = "",
      file = LOG_PATH, append = TRUE)
}

log_msg("[serve.R] starting, bridge=", BRIDGE_URL, " model=", DEFAULT_MODEL)

# ---- contractor's R session -----------------------------------------------

.agent_env <- new.env(parent = globalenv())

local({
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
}, envir = .agent_env)

bootstrap <- Sys.getenv("R_MCP_BOOTSTRAP", "")
if (nzchar(bootstrap) && file.exists(bootstrap)) {
  log_msg("[serve.R] sourcing bootstrap: ", bootstrap)
  sys.source(bootstrap, envir = .agent_env)
}

# ---- contractor inner tools (run in .agent_env) ---------------------------

run_code_impl <- function(code) {
  out <- character()
  con <- textConnection("out", "w", local = TRUE)
  sink(con); sink(con, type = "message")
  status <- "ok"
  tryCatch({
    val <- eval(parse(text = code), envir = .agent_env)
    if (!is.null(val) && !inherits(val, "function")) {
      tryCatch(print(val), error = function(e) cat("[unprintable]"))
    }
  }, error = function(e) {
    status <<- paste("ERROR:", conditionMessage(e))
  })
  sink(type = "message"); sink(); close(con)
  output <- paste(out, collapse = "\n")
  if (nchar(output) > 4000) {
    output <- paste0(substr(output, 1, 4000), "\n... [truncated, ",
                     nchar(output), " chars total]")
  }
  if (status != "ok") output <- paste(output, status, sep = "\n")
  output
}

inspect_var_impl <- function(name) {
  if (!exists(name, envir = .agent_env, inherits = FALSE)) {
    return(paste0("Object '", name, "' does not exist in agent env. ",
                  "Use list_session_objects() to see what's available."))
  }
  obj <- get(name, envir = .agent_env)
  out <- character()
  out <- c(out, paste("class:", paste(class(obj), collapse = ", ")))
  out <- c(out, paste("type:", typeof(obj)))
  if (is.data.frame(obj)) {
    out <- c(out, paste0("dim: ", nrow(obj), " rows x ", ncol(obj), " cols"))
    out <- c(out, "columns:")
    for (col in names(obj)) {
      out <- c(out, paste0("  ", col, " (", class(obj[[col]])[1], ")"))
    }
    out <- c(out, "head(5):")
    out <- c(out, capture.output(print(head(obj, 5))))
  } else if (is.list(obj)) {
    out <- c(out, paste("length:", length(obj)))
    out <- c(out, paste("names:", paste(names(obj)[1:min(20, length(obj))],
                                        collapse = ", ")))
  } else if (is.atomic(obj)) {
    out <- c(out, paste("length:", length(obj)))
    out <- c(out, "head(20):")
    out <- c(out, capture.output(print(head(obj, 20))))
  } else {
    out <- c(out, capture.output(str(obj, max.level = 2)))
  }
  paste(out, collapse = "\n")
}

list_session_objects_impl <- function() {
  objs <- ls(envir = .agent_env)
  if (length(objs) == 0) return("Agent env is empty.")
  classes <- vapply(objs, function(n) class(get(n, envir = .agent_env))[1],
                    character(1))
  paste(sprintf("%-30s %s", objs, classes), collapse = "\n")
}

list_files_impl <- function(path = "~") {
  path <- normalizePath(path, mustWork = FALSE)
  home <- normalizePath(Sys.getenv("HOME"))
  if (!startsWith(path, home)) {
    return(paste("Refused: path", path, "is outside home dir."))
  }
  if (!dir.exists(path)) {
    return(paste("Path not found:", path))
  }
  files <- list.files(path, full.names = FALSE, all.files = FALSE)
  if (length(files) == 0) return(paste("Empty dir:", path))
  info <- file.info(file.path(path, files))
  out <- sprintf("%s %10s %s",
                 ifelse(info$isdir, "d", "-"),
                 ifelse(is.na(info$size), "", format(info$size, big.mark = ",")),
                 files)
  paste(out, collapse = "\n")
}

read_file_impl <- function(path, max_chars = 8000) {
  path <- normalizePath(path, mustWork = FALSE)
  home <- normalizePath(Sys.getenv("HOME"))
  if (!startsWith(path, home)) {
    return(paste("Refused: path", path, "is outside home dir."))
  }
  if (!file.exists(path)) {
    return(paste("File not found:", path))
  }
  content <- paste(readLines(path, warn = FALSE), collapse = "\n")
  if (nchar(content) > max_chars) {
    content <- paste0(substr(content, 1, max_chars),
                      "\n... [truncated, ", nchar(content), " chars total]")
  }
  content
}

MIME_TYPES <- c(plot = "image/png", table = "text/csv",
                html = "text/html", text = "text/plain")

save_artifact_impl <- function(value_expr, kind = "auto",
                               name = NULL, conversation_id = "default",
                               output_dir = NULL, description = NULL) {
  turn_id <- format(Sys.time(), "%Y%m%dT%H%M%S")
  dir <- output_dir %||% file.path(WORKSPACE_ROOT, conversation_id, turn_id)
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  obj <- tryCatch(eval(parse(text = value_expr), envir = .agent_env),
                  error = function(e) {
                    return(paste("ERROR evaluating:", conditionMessage(e)))
                  })
  if (is.character(obj) && length(obj) == 1 && startsWith(obj, "ERROR")) {
    return(obj)
  }
  if (kind == "auto") {
    kind <- if (inherits(obj, "ggplot")) "plot"
            else if (inherits(obj, c("htmlwidget", "shiny.tag"))) "html"
            else if (is.data.frame(obj)) "table"
            else "text"
  }
  if (is.null(name)) name <- paste0("artifact-", substr(digest::digest(obj), 1, 8))
  ext <- switch(kind, plot = "png", table = "csv", html = "html", "txt")
  fname <- paste0(name, ".", ext)
  fpath <- file.path(dir, fname)
  switch(kind,
    plot = {
      ggplot2::ggsave(fpath, obj, width = 8, height = 5, dpi = 100)
    },
    table = {
      write.csv(obj, fpath, row.names = FALSE)
    },
    html = {
      if (inherits(obj, "htmlwidget")) {
        htmlwidgets::saveWidget(obj, fpath, selfcontained = TRUE)
      } else {
        writeLines(as.character(obj), fpath)
      }
    },
    {
      writeLines(if (is.character(obj)) obj else capture.output(print(obj)),
                 fpath)
    }
  )
  size_bytes <- file.info(fpath)$size
  workspace_url <- paste0("http://", Sys.getenv("WORKSPACE_PUBLIC_HOST",
                                                "localhost:7861"),
                          "/?conv=", conversation_id,
                          "&turn=", turn_id,
                          "&name=", name)
  list(
    path          = fpath,
    name          = name,
    kind          = kind,
    mime_type     = unname(MIME_TYPES[kind]) %||% "application/octet-stream",
    description   = description %||% paste(kind, "artifact", name),
    size_bytes    = as.integer(size_bytes),
    workspace_url = workspace_url
  )
}

artifact_to_content <- function(art) {
  inline_limit <- 1024L * 1024L
  if (!is.null(art$mime_type) &&
      startsWith(art$mime_type, "image/") &&
      !is.na(art$size_bytes) &&
      art$size_bytes <= inline_limit &&
      file.exists(art$path)) {
    raw <- readBin(art$path, what = "raw", n = art$size_bytes)
    art$inline_base64 <- jsonlite::base64_enc(raw)
    art$content_type <- "image"
  } else {
    art$content_type <- "resource_link"
    art$uri <- paste0("file://", art$path)
  }
  art
}

read_skill_impl <- function(name) {
  fpath <- file.path(SKILLS_DIR, paste0(name, ".md"))
  if (!file.exists(fpath)) {
    available <- list.files(SKILLS_DIR, pattern = "\\.md$") |>
      sub("\\.md$", "", x = _)
    return(paste("Skill not found:", name,
                 "\nAvailable:", paste(available, collapse = ", ")))
  }
  paste(readLines(fpath, warn = FALSE), collapse = "\n")
}

# ---- inner ellmer tool wrappers (passed to the contractor agent) ----------

build_inner_tools <- function(trace_callback, conversation_id,
                              output_dir, artifact_callback) {
  list(
    ellmer::tool(
      function(code) {
        trace_callback(paste("ran:", first_line(code)))
        run_code_impl(code)
      },
      name = "run_code",
      description = "Evaluate R code in the agent's R session. Returns printed output of the last expression. Use for inspection (str, head, summary), transformation, plotting (use save_artifact for plots, not interactive display).",
      arguments = list(
        code = ellmer::type_string("R code to execute. Multi-line OK.")
      )
    ),
    ellmer::tool(
      function(name) {
        trace_callback(paste("inspected:", name))
        inspect_var_impl(name)
      },
      name = "inspect_var",
      description = "Get a structured summary of an object: class, dim, columns, head. Cheaper than run_code(str()) for the common case.",
      arguments = list(
        name = ellmer::type_string("Object name in the agent env.")
      )
    ),
    ellmer::tool(
      function() {
        trace_callback("listed session objects")
        list_session_objects_impl()
      },
      name = "list_session_objects",
      description = "List all objects available in the agent's R environment with their classes. Call this first if you don't know what data is loaded.",
      arguments = list()
    ),
    ellmer::tool(
      function(path = "~") {
        trace_callback(paste("listed files:", path))
        list_files_impl(path)
      },
      name = "list_files",
      description = "List files in a directory. Restricted to user's home directory.",
      arguments = list(
        path = ellmer::type_string("Path to list. Defaults to home.", required = FALSE)
      )
    ),
    ellmer::tool(
      function(path) {
        trace_callback(paste("read file:", path))
        read_file_impl(path)
      },
      name = "read_file",
      description = "Read a text file. Restricted to home dir. Truncated at 8000 chars.",
      arguments = list(
        path = ellmer::type_string("Path to file.")
      )
    ),
    ellmer::tool(
      function(value_expr, kind = "auto", name = NULL, description = NULL) {
        trace_callback(paste("saved artifact:", name %||% "<auto>"))
        result <- save_artifact_impl(value_expr, kind, name, conversation_id,
                                     output_dir = output_dir,
                                     description = description)
        if (is.list(result)) {
          artifact_callback(result)
          paste0("Saved ", result$kind, " to ", result$path,
                 "\nWorkspace URL: ", result$workspace_url)
        } else result
      },
      name = "save_artifact",
      description = "Save an R object (plot, tibble, htmlwidget, string) to the workspace. Pass an R expression as a string; it will be evaluated in the agent env. Returns a workspace URL the user can open.",
      arguments = list(
        value_expr = ellmer::type_string("R expression that evaluates to the object to save (e.g. 'p_mtcars' or 'ggplot(mtcars,aes(mpg,wt))+geom_point()')."),
        kind = ellmer::type_string("'auto', 'plot', 'table', 'html', or 'text'. Default auto.", required = FALSE),
        name = ellmer::type_string("Optional artifact name. Defaults to a hash.", required = FALSE),
        description = ellmer::type_string("Optional one-line description of the artifact. Surfaced to the orchestrator.", required = FALSE)
      )
    ),
    ellmer::tool(
      function(name) {
        trace_callback(paste("read skill:", name))
        read_skill_impl(name)
      },
      name = "read_skill",
      description = "Read a reusable skill / checklist from the skills directory. Use when you need a standardized procedure (e.g. 'inspect_dataframe', 'fit_lm').",
      arguments = list(
        name = ellmer::type_string("Skill name without .md extension.")
      )
    )
  )
}

`%||%` <- function(a, b) if (is.null(a)) b else a
first_line <- function(s) strsplit(s, "\n", fixed = TRUE)[[1]][1]

# ---- the delegate_to_r MCP tool -------------------------------------------

DELEGATE_TO_R_SCHEMA_VERSION <- "2"

new_run_id <- function() {
  if (requireNamespace("uuid", quietly = TRUE)) {
    return(uuid::UUIDgenerate())
  }
  paste0(format(Sys.time(), "%Y%m%dT%H%M%OS3"), "-",
         paste(sample(c(0:9, letters), 8, TRUE), collapse = ""))
}

delegate_to_r <- function(intent,
                          context_hints = "",
                          model = DEFAULT_MODEL,
                          conversation_id = "default",
                          output_dir = NULL) {

  run_id <- new_run_id()
  log_msg("[delegate_to_r] run_id=", run_id,
          " intent=", first_line(intent),
          " model=", model, " conv=", conversation_id)

  if (is.null(output_dir) || !nzchar(output_dir)) {
    output_dir <- file.path(tempdir(), paste0("r-delegator-", run_id))
  }
  dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

  trace <- list()
  log_call <- function(msg) trace[[length(trace) + 1L]] <<- msg

  artifacts <- list()
  artifact_callback <- function(art) {
    artifacts[[length(artifacts) + 1L]] <<- art
  }

  inner_tools <- build_inner_tools(log_call, conversation_id,
                                   output_dir, artifact_callback)

  contractor_prompt <- read_skill_impl("contractor-prompt")
  if (startsWith(contractor_prompt, "Skill not found")) {
    contractor_prompt <- "You are an R analysis specialist. Use the tools to answer the user's intent. Return a concise synthesis."
  }

  agent <- ellmer::chat_openai(
    base_url      = BRIDGE_URL,
    api_key       = BRIDGE_TOKEN,
    model         = model,
    system_prompt = contractor_prompt,
    echo          = "none"
  )
  agent$set_tools(inner_tools)

  full_intent <- if (nchar(context_hints) > 0) {
    paste0(intent, "\n\n[context: ", context_hints, "]")
  } else intent

  start <- Sys.time()
  exit_code <- 0L
  summary_text <- tryCatch(
    as.character(agent$chat(full_intent)),
    error = function(e) {
      log_call(paste("contractor failed:", conditionMessage(e)))
      exit_code <<- 1L
      paste("I couldn't complete this. Internal error:",
            conditionMessage(e),
            "\nTrace so far:\n",
            paste(unlist(trace), collapse = "\n"))
    }
  )
  duration <- as.numeric(difftime(Sys.time(), start, units = "secs"))

  token_usage <- tryCatch({
    tk <- agent$get_tokens()
    list(
      input      = sum(tk$input %||% 0L),
      output     = sum(tk$output %||% 0L),
      cache_read = sum(tk$cached %||% tk$cache_read %||% 0L)
    )
  }, error = function(e) list(input = NA, output = NA, cache_read = NA))

  artifacts_out <- lapply(artifacts, artifact_to_content)

  log_trace(intent, model, duration, length(trace), length(artifacts_out) > 0)

  result <- list(
    schema_version = DELEGATE_TO_R_SCHEMA_VERSION,
    summary        = summary_text,
    run_id         = run_id,
    exit_code      = exit_code,
    artifacts      = artifacts_out,
    trace          = unlist(trace),
    token_usage    = token_usage,
    # Deprecated aliases — remove after one release.
    synthesis      = summary_text,
    artifact       = if (length(artifacts_out) > 0) artifacts_out[[1]] else NULL
  )
  result
}

log_trace <- function(intent, model, duration_sec, n_tool_calls, has_artifact) {
  entry <- list(
    ts            = format(Sys.time(), "%FT%T"),
    intent        = substr(intent, 1, 200),
    model         = model,
    duration_sec  = round(duration_sec, 2),
    n_tool_calls  = n_tool_calls,
    has_artifact  = has_artifact
  )
  cat(jsonlite::toJSON(entry, auto_unbox = TRUE), "\n",
      file = TRACE_LOG, append = TRUE)
}

# ---- mcptools tool definition ---------------------------------------------

delegate_to_r_tool <- ellmer::tool(
  delegate_to_r,
  name = "delegate_to_r",
  description = "Delegate an analysis task to a specialist Claude agent running inside the user's live R session. Use this whenever you need to inspect, transform, model, or visualize the user's data. Do not use for general R questions you can answer from training; use only when the answer requires the user's actual data or session. Returns structured output (schema_version=2): summary, run_id, exit_code, artifacts[], trace[], token_usage.",
  arguments = list(
    intent          = ellmer::type_string("Plain-language description of what to find out or do."),
    context_hints   = ellmer::type_string("Optional. Things the R agent should know but the user did not repeat.", required = FALSE),
    model           = ellmer::type_string("Bridge model. Defaults to claude-opus-4.6. Use claude-sonnet-4.6 for routine work.", required = FALSE),
    conversation_id = ellmer::type_string("LibreChat conversation id, used to scope artifacts. Pass through if available.", required = FALSE),
    output_dir      = ellmer::type_string("Optional absolute directory for artifacts produced by this delegation. Defaults to a tempdir namespaced by run_id.", required = FALSE)
  )
)

# ---- start the MCP server (blocks the process) ----------------------------

log_msg("[serve.R] entering mcp_server, blocking on stdio")

mcptools::mcp_server(tools = list(delegate_to_r_tool))
