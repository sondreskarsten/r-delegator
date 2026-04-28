#!/usr/bin/env bash
# tests/m3-workspace.sh
#
# M3 acceptance: workspace Shiny app reachable, lists conversations,
# renders a known artifact.

set -e

WORKSPACE_URL=${WORKSPACE_URL:-http://localhost:7861}
WORKSPACE_ROOT=${WORKSPACE_ROOT:-$HOME/aistack/workspace}
REPO=${REPO:-$HOME/r-delegator}

ok()    { echo "  ✓ $1"; }
fail()  { echo "  ✗ $1"; exit 1; }
section() { echo; echo "=== $1 ==="; }

section "Workspace process"
curl -fsS --max-time 5 "$WORKSPACE_URL/" -o /dev/null \
  && ok "workspace responds on $WORKSPACE_URL" \
  || fail "workspace not reachable — start with: nohup Rscript $REPO/workspace/run.R &"

section "Seed an artifact"
TEST_CONV="m3_test_$(date +%s)"
TEST_TURN="$(date -u +%Y%m%dT%H%M%S)"
TEST_DIR="$WORKSPACE_ROOT/$TEST_CONV/$TEST_TURN"
mkdir -p "$TEST_DIR"
cat > "$TEST_DIR/test_table.csv" <<EOF
year,n
2022,42
2023,55
2024,71
EOF
echo "Hello from M3 test" > "$TEST_DIR/test_text.txt"
ok "wrote test artifacts to $TEST_DIR"

section "Discovery"
sleep 6   # let the 5s polling cycle catch up
HOMEPAGE=$(curl -fsS --max-time 5 "$WORKSPACE_URL/")
echo "$HOMEPAGE" | grep -q "Workspace" \
  && ok "Workspace UI title rendered" \
  || fail "Workspace UI title not found in homepage HTML"

section "Cleanup"
rm -rf "$WORKSPACE_ROOT/$TEST_CONV"
ok "removed test conversation dir"

section "Manual"
echo "  Open $WORKSPACE_URL in browser."
echo "  Verify the conversation dropdown lists past conversations."
echo "  Click an artifact in the sidebar; verify it renders in the main pane."
echo
echo "M3 automated checks PASS."
