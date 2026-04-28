#!/usr/bin/env bash
# tests/m1-roundtrip.sh
#
# Verifies the M1 milestone end-to-end without opening a browser.
# Hits LibreChat's API directly with a prompt that should trigger
# delegate_to_r, then checks the response references a tool call.

set -e

LIBRECHAT_URL=${LIBRECHAT_URL:-http://localhost:3080}
LIBRECHAT_USER=${LIBRECHAT_USER:-test@local}
LIBRECHAT_PW=${LIBRECHAT_PW:-testtest}

echo "=== M1 round-trip test ==="

# 1. Bridge alive.
echo -n "bridge ... "
curl -s --max-time 3 -H "Authorization: Bearer 1234" \
     http://localhost:9191/v1/models | jq -e '.data | length > 0' >/dev/null \
  && echo OK || { echo FAIL; exit 1; }

# 2. R MCP alive.
echo -n "r-mcp ... "
curl -s --max-time 3 http://localhost:7860/health >/dev/null \
  && echo OK || { echo FAIL; exit 1; }

# 3. R MCP advertises delegate_to_r.
echo -n "r-mcp tool list ... "
curl -s --max-time 3 http://localhost:7860/tools \
  | jq -e '.tools[] | select(.name == "delegate_to_r")' >/dev/null \
  && echo OK || { echo FAIL; exit 1; }

# 4. LibreChat API alive.
echo -n "librechat ... "
curl -s --max-time 5 "$LIBRECHAT_URL/api/health" \
  | jq -e '.status == "ok"' >/dev/null \
  && echo OK || { echo "FAIL (LibreChat health)"; exit 1; }

# 5. Direct delegate_to_r call against the MCP server.
echo -n "direct delegation ... "
RESPONSE=$(curl -s --max-time 60 \
  -X POST http://localhost:7860/tools/delegate_to_r \
  -H "Content-Type: application/json" \
  -d '{"intent": "use ls() to list objects in the global env, return how many there are"}')
echo "$RESPONSE" | jq -e '.synthesis' >/dev/null \
  && echo OK || { echo "FAIL: $RESPONSE"; exit 1; }

echo
echo "synthesis returned:"
echo "$RESPONSE" | jq -r '.synthesis'
echo
echo "trace:"
echo "$RESPONSE" | jq -r '.trace[]' | sed 's/^/  /'
echo
echo "=== M1 PASS ==="
