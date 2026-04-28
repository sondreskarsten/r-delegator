#!/usr/bin/env Rscript

# tests/m1-roundtrip.R
#
# In-process M1 verification. Bypasses supergateway and LibreChat entirely.
#
# What it does:
#   1. Spawns serve.R as a stdio subprocess via mcptools client config.
#   2. Discovers tools advertised by the server (expects: delegate_to_r).
#   3. Builds an outer ellmer chat that points at the bridge.
#   4. Registers the discovered tools on the outer chat (simulating
#      LibreChat's orchestrator).
#   5. Sends a prompt that should trigger delegation.
#   6. Verifies the synthesis contains numeric content (proving the
#      contractor actually ran R).
#
# This tests everything except the SSE transport and LibreChat's
# parsing. M1 .sh test covers those.
#
# Requires the bridge to be running.

suppressPackageStartupMessages({
  library(ellmer)
  library(mcptools)
  library(jsonlite)
})

find_repo <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) > 0) {
    return(normalizePath(file.path(dirname(sub("^--file=", "", file_arg[1])),
                                   "..")))
  }
  normalizePath("..")
}

REPO         <- find_repo()
BRIDGE_URL   <- Sys.getenv("BRIDGE_URL", "http://localhost:9191/v1")
BRIDGE_TOKEN <- Sys.getenv("BRIDGE_TOKEN", "1234")
MODEL        <- Sys.getenv("DEFAULT_MODEL", "claude-opus-4.6")
SERVE        <- file.path(REPO, "r-mcp", "serve.R")

stopifnot(
  "serve.R missing" = file.exists(SERVE),
  "bridge URL not reachable" =
    !inherits(try(httr::HEAD(BRIDGE_URL, httr::timeout(3)), silent = TRUE),
              "try-error")
)

# ---- write mcp client config ----------------------------------------------

config_path <- tempfile(fileext = ".json")
cfg <- list(
  mcpServers = list(
    `r-delegator` = list(
      command = "Rscript",
      args = list(SERVE),
      env = list(
        MCPTOOLS_CAN_BLOCK_PROCESS = "true",
        BRIDGE_URL = BRIDGE_URL,
        BRIDGE_TOKEN = BRIDGE_TOKEN,
        DEFAULT_MODEL = MODEL,
        WORKSPACE_ROOT = file.path(REPO, "workspace_test"),
        SKILLS_DIR = file.path(REPO, "skills"),
        R_MCP_LOG = file.path(REPO, "r-mcp", "test.log"),
        R_MCP_TRACE_LOG = file.path(REPO, "r-mcp", "test_trace.jsonl")
      )
    )
  )
)
writeLines(toJSON(cfg, auto_unbox = TRUE, pretty = TRUE), config_path)

cat("=== mcp client config ===\n")
cat(readLines(config_path), sep = "\n"); cat("\n")

# ---- discover tools -------------------------------------------------------

cat("\n=== discovering tools ===\n")
tools <- mcp_tools(config = config_path)
cat("discovered:", length(tools), "tool(s)\n")
for (t in tools) cat("  -", t@name, "\n")

stopifnot(
  "no tools discovered" = length(tools) >= 1,
  "delegate_to_r not advertised" =
    any(vapply(tools, function(t) t@name == "delegate_to_r", logical(1)))
)

# ---- outer orchestrator chat ----------------------------------------------

cat("\n=== orchestrator chat with delegate_to_r registered ===\n")

orch_prompt <- paste(
  "You are a chat assistant. The user works in R. You have one tool:",
  "delegate_to_r. Use it whenever the answer requires looking at the",
  "user's R session. After the tool returns, use the synthesis to give",
  "a clear answer with actual numbers."
)

orch <- chat_openai(
  base_url = BRIDGE_URL,
  api_key = BRIDGE_TOKEN,
  model = MODEL,
  system_prompt = orch_prompt,
  echo = "output"
)
orch$set_tools(tools)

prompt <- paste(
  "How many built-in R datasets are accessible in the agent's session?",
  "Use the agent to count them. (Hint: data()$results)"
)

cat("\nuser prompt:", prompt, "\n\n")
reply <- orch$chat(prompt)

cat("\n=== orchestrator final reply ===\n")
cat(as.character(reply), "\n\n")

stopifnot(
  "reply does not contain a number" = grepl("[0-9]", as.character(reply))
)

cat("=== M1 in-process PASS ===\n")
