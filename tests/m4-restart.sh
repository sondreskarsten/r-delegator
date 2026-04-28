#!/usr/bin/env bash
# tests/m4-restart.sh
#
# M4 acceptance: the system survives a full restart with state intact.
# Cannot be fully automated — actual IDE restart is a manual step. This
# script does a "soft restart" by killing all r-delegator processes and
# all LibreChat containers, then runs the startup script and verifies
# everything comes back. A separate manual test (the README walkthrough)
# covers the hard case of the IPA "My Products" reboot.

set -e

REPO=${REPO:-$HOME/r-delegator}
COMPOSE=${COMPOSE:-$HOME/aistack/compose}

ok()    { echo "  ✓ $1"; }
fail()  { echo "  ✗ $1"; exit 1; }
section() { echo; echo "=== $1 ==="; }

section "Pre-conditions"
[ -f "$REPO/startup/user-defined-startup.sh" ] \
  && ok "startup script present" \
  || fail "startup script missing at $REPO/startup/user-defined-startup.sh"

[ -d "$COMPOSE" ] \
  && ok "LibreChat compose dir exists at $COMPOSE" \
  || fail "compose dir missing — deploy LibreChat stack first"

section "Capture pre-state"
curl -fsS --max-time 3 -H "Authorization: Bearer 1234" \
  http://localhost:9191/v1/models > /tmp/m4_pre_bridge.json \
  && ok "bridge alive (pre)" \
  || fail "bridge not alive — start it first; M4 tests RESTART, not COLD START"

curl -fsS --max-time 3 http://localhost:7860/sse -o /dev/null \
  && ok "r-mcp alive (pre)" \
  || echo "  WARN: r-mcp not running — startup will need to cold-start it"

# Capture conversation count from Mongo (via LibreChat compose)
PRE_CONVS=$(sudo docker exec librechat-mongodb mongosh --quiet \
  --eval 'db.getSiblingDB("LibreChat").convos.countDocuments()' 2>/dev/null \
  || echo "?")
ok "pre-restart conversation count: $PRE_CONVS"

section "Soft restart"
echo "  killing host-side processes..."
pkill -f "supergateway.*r-delegator" 2>/dev/null || true
pkill -f "Rscript.*serve.R" 2>/dev/null || true
pkill -f "Rscript.*workspace/run.R" 2>/dev/null || true
pkill -f "vqltest" 2>/dev/null || true

echo "  stopping LibreChat compose stack..."
cd "$COMPOSE"
sudo docker compose -f librechat.yml down

echo "  waiting 5s..."
sleep 5

section "Run startup script"
bash "$REPO/startup/user-defined-startup.sh"

section "Post-conditions"
sleep 10  # give services time to settle

curl -fsS --max-time 5 -H "Authorization: Bearer 1234" \
  http://localhost:9191/v1/models | jq -e '.data | length > 0' >/dev/null \
  && ok "bridge restored" \
  || fail "bridge did not restart"

curl -fsS --max-time 5 http://localhost:7860/sse -o /dev/null \
  && ok "r-mcp restored" \
  || fail "r-mcp did not restart"

curl -fsS --max-time 5 http://localhost:3080/api/health | grep -q "ok" \
  && ok "LibreChat restored" \
  || fail "LibreChat did not restart"

POST_CONVS=$(sudo docker exec librechat-mongodb mongosh --quiet \
  --eval 'db.getSiblingDB("LibreChat").convos.countDocuments()' 2>/dev/null \
  || echo "?")
ok "post-restart conversation count: $POST_CONVS"

if [ "$PRE_CONVS" = "$POST_CONVS" ] && [ "$PRE_CONVS" != "?" ]; then
  ok "conversation history preserved"
elif [ "$PRE_CONVS" = "?" ]; then
  echo "  WARN: could not query Mongo to confirm preservation"
else
  fail "conversation count changed: $PRE_CONVS → $POST_CONVS"
fi

section "Manual (hard restart)"
echo "  Now do an actual IPA Workbench instance restart from My Products."
echo "  Wait 10 minutes for the instance to come back."
echo "  Then re-run this test. Pre/post conversation counts must match"
echo "  AND services must come up without intervention."
echo
echo "M4 soft-restart PASS. Hard-restart is a manual checkpoint."
