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
SESSIONS_ROOT  <- Sys.getenv("R_MCP_SESSIONS_ROOT",
                             file.path(Sys.getenv("HOME"),
                                       ".r-delegator/sessions"))

dir.create(WORKSPACE_ROOT, recursive = TRUE, showWarnings = FALSE)
dir.create(dirname(LOG_PATH), recursive = TRUE, showWarnings = FALSE)
dir.create(SESSIONS_ROOT, recursive = TRUE, showWarnings = FALSE)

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

# Snapshot of the freshly-bootstrapped agent env, used as the seed for
# new conversations.
.agent_env_seed_names <- ls(envir = .agent_env, all.names = TRUE)
.agent_env_seed <- mget(.agent_env_seed_names, envir = .agent_env)

# ---- per-conversation session persistence ---------------------------------

session_dir <- function(conversation_id) {
  file.path(SESSIONS_ROOT, conversation_id)
}

load_session <- function(conversation_id) {
  # Clear current agent env back to the bootstrap seed.
  rm(list = ls(envir = .agent_env, all.names = TRUE), envir = .agent_env)
  for (nm in names(.agent_env_seed)) {
    assign(nm, .agent_env_seed[[nm]], envir = .agent_env)
  }

  dir <- session_dir(conversation_id)
  if (!dir.exists(dir)) {
    dir.create(dir, recursive = TRUE, showWarnings = FALSE)
    log_msg("[load_session] new conversation: ", conversation_id)
    return(invisible(NULL))
  }

  env_path <- file.path(dir, "env.rds")
  if (file.exists(env_path)) {
    saved <- tryCatch(readRDS(env_path), error = function(e) {
      log_msg("[load_session] failed to read env.rds: ", conditionMessage(e))
      NULL
    })
    if (is.list(saved)) {
      for (nm in names(saved)) {
        assign(nm, saved[[nm]], envir = .agent_env)
      }
    }
  }

  manifest_path <- file.path(dir, "manifest.json")
  if (file.exists(manifest_path)) {
    manifest <- tryCatch(jsonlite::fromJSON(manifest_path),
                         error = function(e) NULL)
    if (!is.null(manifest)) {
      pkgs <- manifest$packages
      if (length(pkgs) > 0) {
        for (p in pkgs) {
          suppressPackageStartupMessages(
            tryCatch(
              do.call(library, list(p, character.only = TRUE,
                                    quietly = TRUE)),
              error = function(e) {
                log_msg("[load_session] could not attach pkg ", p, ": ",
                        conditionMessage(e))
              }
            )
          )
        }
      }
      if (!is.null(manifest$cwd) && dir.exists(manifest$cwd)) {
        try(setwd(manifest$cwd), silent = TRUE)
      }
    }
  }
  invisible(NULL)
}

save_session <- function(conversation_id) {
  dir <- session_dir(conversation_id)
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)

  # Snapshot user-created objects (everything not in the seed).
  cur_names <- ls(envir = .agent_env, all.names = TRUE)
  user_names <- setdiff(cur_names, .agent_env_seed_names)
  user_objs <- list()
  for (nm in user_names) {
    val <- tryCatch(get(nm, envir = .agent_env), error = function(e) NULL)
    ok <- tryCatch({
      serialize(val, NULL); TRUE
    }, error = function(e) FALSE)
    if (ok) user_objs[[nm]] <- val
  }
  saveRDS(user_objs, file.path(dir, "env.rds"))

  attached <- grep("^package:", search(), value = TRUE)
  pkgs <- sub("^package:", "", attached)
  pkgs <- setdiff(pkgs, c("base", "stats", "graphics", "grDevices",
                          "utils", "datasets", "methods"))

  artifacts <- character()
  conv_workspace <- file.path(WORKSPACE_ROOT, conversation_id)
  if (dir.exists(conv_workspace)) {
    artifacts <- list.files(conv_workspace, recursive = TRUE,
                            full.names = FALSE)
  }

  manifest <- list(
    conversation_id = conversation_id,
    updated_at      = format(Sys.time(), "%FT%T"),
    cwd             = getwd(),
    packages        = pkgs,
    artifacts       = artifacts
  )
  writeLines(jsonlite::toJSON(manifest, auto_unbox = TRUE, pretty = TRUE),
             file.path(dir, "manifest.json"))
  invisible(NULL)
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

save_artifact_impl <- function(value_expr, kind = "auto",
                               name = NULL, conversation_id = "default") {
  turn_id <- format(Sys.time(), "%Y%m%dT%H%M%S")
  dir <- file.path(WORKSPACE_ROOT, conversation_id, turn_id)
  dir.create(dir, recursive = TRUE, showWarnings = FALSE)
  obj <- tryCatch(eval(parse(text = value_expr), envir = .agent_env),
                  error = function(e) {
                    return(paste("ERROR evaluating:", conditionMessage(e)))
                  })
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
  workspace_url <- paste0("http://", Sys.getenv("WORKSPACE_PUBLIC_HOST",
                                                "localhost:7861"),
                          "/?conv=", conversation_id,
                          "&turn=", turn_id,
                          "&name=", name)
  list(path = fpath, workspace_url = workspace_url, kind = kind)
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

build_inner_tools <- function(trace_callback, conversation_id) {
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
      function(value_expr, kind = "auto", name = NULL) {
        trace_callback(paste("saved artifact:", name %||% "<auto>"))
        result <- save_artifact_impl(value_expr, kind, name, conversation_id)
        if (is.list(result)) {
          paste0("Saved ", result$kind, " to ", result$path,
                 "\nWorkspace URL: ", result$workspace_url)
        } else result
      },
      name = "save_artifact",
      description = "Save an R object (plot, tibble, htmlwidget, string) to the workspace. Pass an R expression as a string; it will be evaluated in the agent env. Returns a workspace URL the user can open.",
      arguments = list(
        value_expr = ellmer::type_string("R expression that evaluates to the object to save (e.g. 'p_mtcars' or 'ggplot(mtcars,aes(mpg,wt))+geom_point()')."),
        kind = ellmer::type_string("'auto', 'plot', 'table', 'html', or 'text'. Default auto.", required = FALSE),
        name = ellmer::type_string("Optional artifact name. Defaults to a hash.", required = FALSE)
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

delegate_to_r <- function(intent,
                          context_hints = "",
                          model = DEFAULT_MODEL,
                          conversation_id = NULL) {

  if (is.null(conversation_id) || !nzchar(conversation_id)) {
    fallback <- paste0("fallback-",
                       substr(digest::digest(intent, algo = "sha256"), 1, 16))
    log_msg("[delegate_to_r] WARNING: conversation_id missing; ",
            "using ", fallback)
    conversation_id <- fallback
  }

  log_msg("[delegate_to_r] intent=", first_line(intent),
          " model=", model, " conv=", conversation_id)

  load_session(conversation_id)

  trace <- character()
  log_call <- function(msg) trace <<- c(trace, msg)

  inner_tools <- build_inner_tools(log_call, conversation_id)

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
  synthesis <- tryCatch(
    agent$chat(full_intent),
    error = function(e) {
      log_call(paste("contractor failed:", conditionMessage(e)))
      paste("I couldn't complete this. Internal error:",
            conditionMessage(e),
            "\nTrace so far:\n", paste(trace, collapse = "\n"))
    }
  )
  duration <- as.numeric(difftime(Sys.time(), start, units = "secs"))

  tryCatch(save_session(conversation_id), error = function(e) {
    log_msg("[delegate_to_r] save_session failed: ", conditionMessage(e))
  })

  # Find latest artifact in this conversation, if any
  artifact <- find_latest_artifact(conversation_id)

  log_trace(intent, model, duration, length(trace), !is.null(artifact))

  list(
    synthesis = as.character(synthesis),
    trace     = trace,
    artifact  = artifact
  )
}

find_latest_artifact <- function(conversation_id) {
  conv_dir <- file.path(WORKSPACE_ROOT, conversation_id)
  if (!dir.exists(conv_dir)) return(NULL)
  turn_dirs <- list.dirs(conv_dir, recursive = FALSE)
  if (length(turn_dirs) == 0) return(NULL)
  latest <- turn_dirs[which.max(file.info(turn_dirs)$mtime)]
  files <- list.files(latest, full.names = TRUE)
  if (length(files) == 0) return(NULL)
  newest_file <- files[which.max(file.info(files)$mtime)]
  if (as.numeric(difftime(Sys.time(), file.info(newest_file)$mtime,
                          units = "secs")) > 30) return(NULL)
  ext <- tools::file_ext(newest_file)
  kind <- switch(ext, png = "plot", csv = "table", html = "html", "text")
  rel_parts <- strsplit(substr(newest_file, nchar(WORKSPACE_ROOT) + 2,
                               nchar(newest_file)), "/", fixed = TRUE)[[1]]
  if (length(rel_parts) < 3) return(NULL)
  conv_id <- rel_parts[1]
  turn_id <- rel_parts[2]
  art_name <- tools::file_path_sans_ext(rel_parts[3])
  list(
    kind = kind,
    path = newest_file,
    workspace_url = paste0("http://",
                           Sys.getenv("WORKSPACE_PUBLIC_HOST", "localhost:7861"),
                           "/?conv=", conv_id,
                           "&turn=", turn_id,
                           "&name=", art_name)
  )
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
  description = "Delegate an analysis task to a specialist Claude agent running inside the user's live R session. Use this whenever you need to inspect, transform, model, or visualize the user's data. Do not use for general R questions you can answer from training; use only when the answer requires the user's actual data or session.",
  arguments = list(
    intent          = ellmer::type_string("Plain-language description of what to find out or do."),
    context_hints   = ellmer::type_string("Optional. Things the R agent should know but the user did not repeat.", required = FALSE),
    model           = ellmer::type_string("Bridge model. Defaults to claude-opus-4.6. Use claude-sonnet-4.6 for routine work.", required = FALSE),
    conversation_id = ellmer::type_string("Stable identifier for the LibreChat thread this call belongs to. REQUIRED so multi-turn delegations share state (loaded data, working dir, prior artifacts). If LibreChat does not template a thread id for you, derive a deterministic one: SHA-256 of the first user message of the thread, or a UUID you assign on first delegation and reuse for the rest of the thread.", required = TRUE)
  )
)

# ---- start the MCP server (blocks the process) ----------------------------

log_msg("[serve.R] entering mcp_server, blocking on stdio")

mcptools::mcp_server(tools = list(delegate_to_r_tool))
