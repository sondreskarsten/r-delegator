#!/usr/bin/env bash
# tests/m6-conversation-id.sh
#
# TODO-2 acceptance: per-conversation_id state isolation + persistence.
# Exercises load_session / save_session directly without spinning up MCP.

set -e

REPO=${REPO:-$HOME/r-delegator}
cd "$REPO"

echo "=== M6: conversation_id session keying ==="
echo

export R_MCP_SESSIONS_ROOT="$(mktemp -d)"
trap 'rm -rf "$R_MCP_SESSIONS_ROOT"' EXIT

Rscript --no-save - <<'EOF'
suppressPackageStartupMessages({
  library(ellmer)
  library(testthat)
})

src <- readLines(file.path(Sys.getenv("HOME"),
                           "r-delegator/r-mcp/serve.R"))
end_idx <- grep("^# ---- contractor inner tools", src) - 1
eval(parse(text = paste(src[1:end_idx], collapse = "\n")))

cat("Loaded session helpers. SESSIONS_ROOT=", SESSIONS_ROOT, "\n", sep = "")

test_that("a fresh conversation creates its session dir lazily", {
  load_session("conv-A")
  expect_true(dir.exists(file.path(SESSIONS_ROOT, "conv-A")))
})

test_that("objects assigned in conv-A persist across reload of conv-A", {
  load_session("conv-A")
  assign("only_in_A", data.frame(x = 1:5), envir = .agent_env)
  save_session("conv-A")

  load_session("conv-B")
  expect_false(exists("only_in_A", envir = .agent_env, inherits = FALSE))

  load_session("conv-A")
  expect_true(exists("only_in_A", envir = .agent_env, inherits = FALSE))
  expect_equal(nrow(get("only_in_A", envir = .agent_env)), 5)
})

test_that("conv-B does not see conv-A state", {
  load_session("conv-A")
  assign("a_only", 42, envir = .agent_env)
  save_session("conv-A")

  load_session("conv-B")
  expect_false(exists("a_only", envir = .agent_env, inherits = FALSE))
  assign("b_only", 99, envir = .agent_env)
  save_session("conv-B")

  load_session("conv-A")
  expect_false(exists("b_only", envir = .agent_env, inherits = FALSE))
  expect_true(exists("a_only", envir = .agent_env, inherits = FALSE))
})

test_that("manifest.json records cwd, packages, artifacts", {
  load_session("conv-M")
  save_session("conv-M")
  m <- jsonlite::fromJSON(file.path(SESSIONS_ROOT, "conv-M", "manifest.json"))
  expect_equal(m$conversation_id, "conv-M")
  expect_true("packages" %in% names(m))
  expect_true("cwd" %in% names(m))
  expect_true("artifacts" %in% names(m))
})

test_that("missing conversation_id triggers fallback warning path", {
  # Simulate the validation block from delegate_to_r.
  cid <- NULL
  intent <- "summarize mtcars"
  if (is.null(cid) || !nzchar(cid)) {
    cid <- paste0("fallback-",
                  substr(digest::digest(intent, algo = "sha256"), 1, 16))
  }
  expect_match(cid, "^fallback-[0-9a-f]{16}$")
  load_session(cid)
  expect_true(dir.exists(file.path(SESSIONS_ROOT, cid)))
})

cat("\nM6 ok.\n")
EOF
