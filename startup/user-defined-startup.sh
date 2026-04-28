#!/bin/bash
# startup/user-defined-startup.sh
#
# Append to (or symlink as) ~/admin-scripts/user-defined-startup.sh
# Idempotent: safe to run multiple times.

LOG=~/admin-scripts/user-defined-startup.log
exec >> "$LOG" 2>&1
echo "=== r-delegator startup $(date -u +%FT%TZ) ==="

REPO=~/r-delegator
COMPOSE=~/aistack/compose

# 1. Wait for Docker daemon.
for i in $(seq 1 30); do
  docker info >/dev/null 2>&1 && break
  sleep 2
done

# 2. Find the RStudio container ID for network_mode wiring.
RSTUDIO_CID=$(docker ps --filter name=rstudio-server --format '{{.ID}}' | head -1)
if [ -z "$RSTUDIO_CID" ]; then
  echo "WARN: no rstudio-server container found, network_mode trick won't work"
fi
echo "$RSTUDIO_CID" > /tmp/rstudio_cid

# 3. Bridge — restart if not responding.
if ! curl -s --max-time 3 -H "Authorization: Bearer 1234" \
     http://localhost:9191/v1/models > /dev/null; then
  echo "starting bridge..."
  pkill -f "vqltest" 2>/dev/null
  nohup bash ~/vqltest/start-bridge.sh > ~/vqltest/bridge.log 2>&1 &
  sleep 5
fi

# 4. R MCP server — restart if not responding.
if ! curl -s --max-time 3 http://localhost:7860/health > /dev/null; then
  echo "starting r-mcp..."
  pkill -f "r-mcp/serve.R" 2>/dev/null
  cd "$REPO/r-mcp"
  nohup Rscript serve.R > "$REPO/r-mcp/serve.log" 2>&1 &
  sleep 8
fi

# 5. LibreChat compose stack — bring up if not running.
cd "$COMPOSE"
# Template the compose file with the RStudio container ID.
sed -i.bak \
  -e "s|network_mode:.*\"container:.*\"|network_mode: \"container:$RSTUDIO_CID\"|" \
  librechat.yml
sudo docker compose -f librechat.yml --env-file .env up -d

echo "=== startup done $(date -u +%FT%TZ) ==="
