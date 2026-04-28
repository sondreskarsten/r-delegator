#!/usr/bin/env bash
# r-mcp/run-supergateway.sh
#
# Wraps the stdio R MCP server (Rscript serve.R) in supergateway, which
# exposes it as an SSE HTTP endpoint at the given port. LibreChat (in a
# sibling container) reaches this via host.docker.internal:7860.
#
# Run on the IPA host directly. Started by user-defined-startup.sh.
#
# Requires: node + npx + supergateway. supergateway available on Nexus
# npm proxy as @supercorp/supergateway. If npm is not on the host, see
# README for the fallback (fetch supergateway as a single binary release).

set -e

REPO_DIR=${REPO_DIR:-$HOME/r-delegator}
PORT=${R_MCP_PORT:-7860}
LOG=${R_MCP_LOG:-$REPO_DIR/r-mcp/serve.log}

mkdir -p "$(dirname "$LOG")"

cd "$REPO_DIR/r-mcp"

export MCPTOOLS_CAN_BLOCK_PROCESS=true
export BRIDGE_URL="${BRIDGE_URL:-http://localhost:9191/v1}"
export BRIDGE_TOKEN="${BRIDGE_TOKEN:-1234}"
export DEFAULT_MODEL="${DEFAULT_MODEL:-claude-opus-4.6}"
export WORKSPACE_ROOT="${WORKSPACE_ROOT:-$HOME/aistack/workspace}"
export SKILLS_DIR="${SKILLS_DIR:-$REPO_DIR/skills}"
export R_MCP_BOOTSTRAP="${R_MCP_BOOTSTRAP:-$REPO_DIR/r-mcp/bootstrap.R}"
export R_MCP_LOG="$LOG"
export R_MCP_TRACE_LOG="$REPO_DIR/r-mcp/trace.jsonl"

echo "[$(date -u +%FT%TZ)] starting supergateway on port $PORT" >> "$LOG"

exec npx -y supergateway \
  --stdio "Rscript $REPO_DIR/r-mcp/serve.R" \
  --port "$PORT" \
  --host 0.0.0.0 \
  --logLevel info \
  >> "$LOG" 2>&1
