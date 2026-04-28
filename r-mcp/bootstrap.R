# r-mcp/bootstrap.R
#
# Optional. Sourced into the agent's R environment when the MCP server
# starts, if R_MCP_BOOTSTRAP env var points to this file.
#
# Use this to pre-load common datasets or data sources the agent should
# always have access to.
#
# Example:
#   konkurs_master  <- arrow::read_parquet("/data/konkurs_master.parquet")
#   unified_ledger  <- arrow::read_parquet("/data/unified_ledger.parquet")
#
# Keep this file SMALL. Big data slows server startup. Better to load
# lazily — the agent can call run_code('load_my_data()') if needed.
#
# This stub bootstrap loads nothing. Edit per-deployment.

cat("[bootstrap.R] no bootstrap data configured\n")
