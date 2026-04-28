#!/bin/bash
# startup/user-defined-startup.sh
#
# Source this from ~/admin-scripts/user-defined-startup.sh OR symlink:
#   ln -sf ~/r-delegator/startup/user-defined-startup.sh \
#          ~/admin-scripts/user-defined-startup.sh
#
# Idempotent: safe to run on every boot and on demand.

set +e   # log and continue past failures

REPO=${REPO:-$HOME/r-delegator}
COMPOSE=${COMPOSE:-$HOME/aistack/compose}
LOG=${STARTUP_LOG:-$HOME/admin-scripts/user-defined-startup.log}
mkdir -p "$(dirname "$LOG")"
exec >> "$LOG" 2>&1
echo
echo "=== r-delegator startup $(date -u +%FT%TZ) ==="

# ---- 1. Wait for Docker daemon -------------------------------------------

for i in $(seq 1 30); do
  docker info >/dev/null 2>&1 && break
  sleep 2
done
if ! docker info >/dev/null 2>&1; then
  echo "FATAL: Docker daemon not reachable after 60s"
  exit 1
fi

# ---- 2. Find RStudio container ID for network_mode wiring ----------------

RSTUDIO_CID=$(docker ps --filter name=rstudio-server --format '{{.ID}}' | head -1)
if [ -z "$RSTUDIO_CID" ]; then
  echo "WARN: no rstudio-server container found, network_mode trick will fail"
else
  echo "RStudio container: $RSTUDIO_CID"
  echo "$RSTUDIO_CID" > /tmp/rstudio_cid
fi

# ---- 3. Bridge ------------------------------------------------------------

bridge_alive() {
  curl -fsS --max-time 3 -H "Authorization: Bearer 1234" \
       http://localhost:9191/v1/models > /dev/null 2>&1
}

if bridge_alive; then
  echo "bridge: already up"
else
  echo "bridge: starting"
  pkill -f "vqltest" 2>/dev/null
  if [ -f "$HOME/vqltest/start-bridge.sh" ]; then
    nohup bash "$HOME/vqltest/start-bridge.sh" > "$HOME/vqltest/bridge.log" 2>&1 &
    sleep 5
    bridge_alive && echo "bridge: up" || echo "bridge: FAILED"
  else
    echo "bridge: start-bridge.sh not found at ~/vqltest/, skipping"
  fi
fi

# ---- 4. R MCP server (via supergateway) ----------------------------------

mcp_alive() {
  curl -fsS --max-time 3 http://localhost:7860/sse > /dev/null 2>&1
}

if mcp_alive; then
  echo "r-mcp: already up"
else
  echo "r-mcp: starting"
  pkill -f "supergateway.*$REPO/r-mcp" 2>/dev/null
  pkill -f "Rscript $REPO/r-mcp/serve.R" 2>/dev/null
  if [ -x "$REPO/r-mcp/run-supergateway.sh" ]; then
    nohup bash "$REPO/r-mcp/run-supergateway.sh" \
      > "$REPO/r-mcp/supergateway.log" 2>&1 &
    for i in $(seq 1 20); do
      sleep 1
      mcp_alive && break
    done
    mcp_alive && echo "r-mcp: up on :7860" || echo "r-mcp: FAILED"
  else
    echo "r-mcp: run-supergateway.sh not executable at $REPO"
  fi
fi

# ---- 5. Workspace Shiny app (M3) -----------------------------------------

workspace_alive() {
  curl -fsS --max-time 3 http://localhost:7861/ > /dev/null 2>&1
}

if [ -f "$REPO/workspace/app.R" ]; then
  if workspace_alive; then
    echo "workspace: already up"
  else
    echo "workspace: starting"
    pkill -f "Rscript.*workspace/app.R" 2>/dev/null
    nohup Rscript "$REPO/workspace/run.R" \
      > "$REPO/workspace/workspace.log" 2>&1 &
    for i in $(seq 1 20); do
      sleep 1
      workspace_alive && break
    done
    workspace_alive && echo "workspace: up on :7861" || echo "workspace: FAILED"
  fi
else
  echo "workspace: app.R not present, skipping (M3 not deployed yet)"
fi

# ---- 6. LibreChat compose stack ------------------------------------------

if [ -d "$COMPOSE" ] && [ -f "$COMPOSE/librechat.yml" ]; then
  cd "$COMPOSE"

  if [ -n "$RSTUDIO_CID" ]; then
    sed -i.bak \
      -e "s|network_mode:.*\"container:.*\"|network_mode: \"container:$RSTUDIO_CID\"|" \
      librechat.yml
  fi

  cp -f "$REPO/libchat/librechat.yaml" "$COMPOSE/librechat.yaml"
  cp -f "$REPO/libchat/docker-compose.override.yml" \
        "$COMPOSE/docker-compose.override.yml"

  echo "librechat: docker compose up -d"
  sudo docker compose -f librechat.yml --env-file .env up -d
else
  echo "librechat: $COMPOSE not found, skipping"
fi

echo "=== startup done $(date -u +%FT%TZ) ==="
