#!/usr/bin/env bash
# tests/m2-tools.sh
#
# M2 acceptance: contractor's full v0 tool set is wired and works.
# Spawns a stand-alone Rscript that loads the same code paths used by the
# MCP server and exercises each inner tool directly, bypassing MCP/LibreChat.
# This catches R-side bugs without needing the chat surface.

set -e

REPO=${REPO:-$HOME/r-delegator}
cd "$REPO"

echo "=== M2: contractor tool exercises ==="
echo

Rscript --no-save - <<'EOF'
suppressPackageStartupMessages({
  library(ellmer)
  library(testthat)
})

source(file.path(Sys.getenv("HOME"), "r-delegator/r-mcp/serve.R"),
       local = FALSE,
       chdir = TRUE,
       echo = FALSE,
       skip.echo = -1)

# `serve.R` calls mcp_server() which blocks. We need the helpers without
# the block. Workaround: source up to the build_inner_tools function, then
# stop. Cleaner: refactor serve.R to expose helpers separately. For now,
# we test the impls directly.

setwd(file.path(Sys.getenv("HOME"), "r-delegator"))

# Re-source just the impl functions
src <- readLines("r-mcp/serve.R")
end_idx <- grep("^# ---- inner ellmer tool wrappers", src) - 1
eval(parse(text = paste(src[1:end_idx], collapse = "\n")))

cat("Loaded helpers.\n")

# Smoke: each impl returns a string and doesn't error
test_that("run_code_impl evaluates simple expressions", {
  out <- run_code_impl("2 + 2")
  expect_match(out, "4")
})

test_that("run_code_impl captures errors gracefully", {
  out <- run_code_impl("nonexistent_function()")
  expect_match(out, "ERROR")
})

test_that("inspect_var_impl handles missing vars", {
  out <- inspect_var_impl("does_not_exist")
  expect_match(out, "does not exist")
})

test_that("inspect_var_impl summarizes data frames", {
  assign("mtcars_test", mtcars, envir = .agent_env)
  out <- inspect_var_impl("mtcars_test")
  expect_match(out, "data.frame")
  expect_match(out, "32 rows")
})

test_that("list_session_objects_impl lists names", {
  assign("foo_test", 1:3, envir = .agent_env)
  out <- list_session_objects_impl()
  expect_match(out, "foo_test")
})

test_that("list_files_impl lists home", {
  out <- list_files_impl("~")
  expect_true(nchar(out) > 0)
})

test_that("list_files_impl refuses paths outside home", {
  out <- list_files_impl("/etc")
  expect_match(out, "Refused")
})

test_that("read_skill_impl finds existing skill", {
  out <- read_skill_impl("contractor-prompt")
  expect_true(nchar(out) > 100)
})

test_that("read_skill_impl reports missing skills", {
  out <- read_skill_impl("not_a_real_skill")
  expect_match(out, "not found")
})

test_that("save_artifact_impl saves a ggplot", {
  if (!requireNamespace("ggplot2", quietly = TRUE)) skip("no ggplot2")
  assign("p_test",
         ggplot2::ggplot(mtcars, ggplot2::aes(mpg, wt)) + ggplot2::geom_point(),
         envir = .agent_env)
  result <- save_artifact_impl("p_test", kind = "plot",
                                name = "test_plot",
                                conversation_id = "m2_test")
  expect_true(file.exists(result$path))
  expect_match(result$workspace_url, "/workspace/m2_test/")
})

cat("\n✓ M2 contractor tools all pass\n")
EOF

echo
echo "M2 PASS"
